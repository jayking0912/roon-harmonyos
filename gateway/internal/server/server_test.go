package server

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os/exec"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"
	"github.com/roon-harmonyos/gateway/internal/audio"
	"github.com/roon-harmonyos/gateway/internal/config"
	"github.com/roon-harmonyos/gateway/internal/moo"
	"github.com/roon-harmonyos/gateway/internal/slimproto"
)

func setupTestServer(t *testing.T, coreServer *httptest.Server) (*Server, *audio.Hub, *AudioPipeline, config.Config) {
	t.Helper()
	u, _ := url.Parse(coreServer.URL)
	hostParts := strings.Split(u.Host, ":")
	port, _ := strconv.Atoi(hostParts[1])

	cfg := config.Default()
	cfg.AuthToken = "test-secret-token"
	cfg.RoonCoreHost = hostParts[0]
	cfg.RoonHTTPPort = port
	cfg.DataDir = t.TempDir()
	cfg.ImageCacheMaxMB = 8

	hub := audio.NewHub()
	pipeline := NewAudioPipeline(cfg, hub)
	srv := New(cfg, hub, pipeline)
	return srv, hub, pipeline, cfg
}

func TestAuthAndManifestAndImageCache(t *testing.T) {
	var imageHits atomic.Int32
	upgrader := websocket.Upgrader{CheckOrigin: func(r *http.Request) bool { return true }}
	mockCore := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/api":
			conn, err := upgrader.Upgrade(w, r, nil)
			if err != nil {
				return
			}
			defer conn.Close()
			for {
				mt, raw, err := conn.ReadMessage()
				if err != nil {
					return
				}
				m, _ := moo.ParseMessage(raw)
				if m.Name == "com.roonlabs.registry:1/info" {
					resp, _ := moo.Message{
						Verb:    moo.VerbComplete,
						Name:    "Success",
						Headers: map[string]string{"Request-Id": m.Headers["Request-Id"]},
						Body:    []byte(`{"core_id":"c1","display_name":"MockCore","display_version":"1.8"}`),
					}.Marshal()
					_ = conn.WriteMessage(mt, resp)
				} else {
					// Echo any other MOO/1 frame back
					_ = conn.WriteMessage(mt, raw)
				}
			}
		case strings.HasPrefix(r.URL.Path, "/api/image/"):
			imageHits.Add(1)
			w.Header().Set("Content-Type", "image/png")
			_, _ = w.Write([]byte("PNGDATA"))
		default:
			http.NotFound(w, r)
		}
	}))
	defer mockCore.Close()

	srv, _, _, _ := setupTestServer(t, mockCore)
	gw := httptest.NewServer(srv.Handler())
	defer gw.Close()

	// 1. /healthz works without auth
	res, err := http.Get(gw.URL + "/healthz")
	if err != nil || res.StatusCode != 200 {
		t.Fatalf("/healthz err=%v code=%v", err, res)
	}
	_ = res.Body.Close()

	// 2. /ohos/manifest rejects missing or wrong token
	res, _ = http.Get(gw.URL + "/ohos/manifest")
	if res.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", res.StatusCode)
	}
	_ = res.Body.Close()

	// 3. /ohos/manifest succeeds with Bearer token
	req, _ := http.NewRequest(http.MethodGet, gw.URL+"/ohos/manifest", nil)
	req.Header.Set("Authorization", "Bearer test-secret-token")
	res, err = http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != 200 {
		t.Fatalf("manifest failed: err=%v status=%v", err, res)
	}
	var man ManifestResponse
	if err := json.NewDecoder(res.Body).Decode(&man); err != nil {
		t.Fatal(err)
	}
	_ = res.Body.Close()
	if !man.CoreOnline || man.Core.DisplayName != "MockCore" || man.StreamEpoch != 1 {
		t.Fatalf("unexpected manifest: %+v", man)
	}

	// 4. Image proxy + cache check (2 requests -> 1 upstream hit)
	for i := 0; i < 2; i++ {
		ireq, _ := http.NewRequest(http.MethodGet, gw.URL+"/api/image/album123?scale=fit&width=300", nil)
		ireq.Header.Set("X-Gateway-Token", "test-secret-token")
		ires, err := http.DefaultClient.Do(ireq)
		if err != nil || ires.StatusCode != 200 {
			t.Fatalf("image fetch #%d failed: %v", i, err)
		}
		b, _ := io.ReadAll(ires.Body)
		_ = ires.Body.Close()
		if string(b) != "PNGDATA" {
			t.Fatalf("bad image body: %q", string(b))
		}
	}
	if imageHits.Load() != 1 {
		t.Fatalf("expected 1 upstream image hit (cached), got %d", imageHits.Load())
	}

	// 5. Path traversal check
	treq, _ := http.NewRequest(http.MethodGet, gw.URL+"/api/image/../etc/passwd?token=test-secret-token", nil)
	tres, _ := http.DefaultClient.Do(treq)
	if tres.StatusCode != http.StatusBadRequest && tres.StatusCode != http.StatusNotFound {
		t.Fatalf("expected 400/404 on traversal, got %d", tres.StatusCode)
	}
	_ = tres.Body.Close()

	// 6. MOO/1 WS proxy test
	wsURL := "ws" + strings.TrimPrefix(gw.URL, "http") + "/api?token=test-secret-token"
	wsConn, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("WS proxy dial error: %v", err)
	}
	defer wsConn.Close()
	pingMsg, _ := moo.Message{
		Verb:    moo.VerbRequest,
		Name:    "com.roonlabs.browse:1/browse",
		Headers: map[string]string{"Request-Id": "5"},
		Body:    []byte(`{"hierarchy":"browse"}`),
	}.Marshal()
	if err := wsConn.WriteMessage(websocket.BinaryMessage, pingMsg); err != nil {
		t.Fatal(err)
	}
	_, echoed, err := wsConn.ReadMessage()
	if err != nil || !bytes.Equal(echoed, pingMsg) {
		t.Fatalf("WS proxy echo mismatch: err=%v", err)
	}
}

func TestAudioStreamAndControlWebSockets(t *testing.T) {
	mockCore := httptest.NewServer(http.NotFoundHandler())
	defer mockCore.Close()

	srv, hub, pipeline, _ := setupTestServer(t, mockCore)
	gw := httptest.NewServer(srv.Handler())
	defer gw.Close()

	wsBase := "ws" + strings.TrimPrefix(gw.URL, "http")

	// Connect audio control WS
	ctrlConn, _, err := websocket.DefaultDialer.Dial(wsBase+"/ohos/audio/control?token=test-secret-token", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ctrlConn.Close()

	var initial ControlEvent
	if err := ctrlConn.ReadJSON(&initial); err != nil {
		t.Fatal(err)
	}
	if initial.Type != "state" || initial.Epoch != 1 {
		t.Fatalf("unexpected initial control event: %+v", initial)
	}

	// Connect audio stream WS (opus)
	streamConn, _, err := websocket.DefaultDialer.Dial(wsBase+"/ohos/audio/stream?codec=opus&token=test-secret-token", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer streamConn.Close()

	// Publish frame & flush via pipeline volume/pause
	time.Sleep(50 * time.Millisecond)
	hub.Publish("opus", audio.Frame{
		Codec:         audio.CodecOpusPkt,
		Channels:      2,
		BitsPerSample: 16,
		SampleRate:    48000,
		Payload:       []byte{0xAA, 0xBB},
	}, false)

	_, rawFrame, err := streamConn.ReadMessage()
	if err != nil {
		t.Fatal(err)
	}
	got, err := audio.ReadFrame(bytes.NewReader(rawFrame))
	if err != nil || got.Codec != audio.CodecOpusPkt || len(got.Payload) != 2 {
		t.Fatalf("bad streamed ROHA frame: err=%v got=%+v", err, got)
	}

	pipeline.HandlePause(true)
	var pauseEv ControlEvent
	if err := ctrlConn.ReadJSON(&pauseEv); err != nil || !pauseEv.Paused {
		t.Fatalf("expected paused event, err=%v ev=%+v", err, pauseEv)
	}

	pipeline.HandleVolume(slimproto.VolumeUpdate{LeftGain: 0.4, RightGain: 0.6})
	var volEv ControlEvent
	if err := ctrlConn.ReadJSON(&volEv); err != nil || volEv.Volume != 0.5 {
		t.Fatalf("expected volume=0.5, err=%v ev=%+v", err, volEv)
	}

	if err := ctrlConn.WriteJSON(map[string]string{"type": "request_flush"}); err != nil {
		t.Fatal(err)
	}
	var flushEv ControlEvent
	if err := ctrlConn.ReadJSON(&flushEv); err != nil || flushEv.Type != "flush" || flushEv.Epoch <= initial.Epoch {
		t.Fatalf("expected flush broadcast with bumped epoch, err=%v ev=%+v", err, flushEv)
	}

	// Test HTTP chunked audio stream endpoint & SlimStreamStart pipeline with real ffmpeg
	if _, err := exec.LookPath("ffmpeg"); err == nil {
		genCmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error",
			"-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=0.25",
			"-ac", "2", "-f", "s16le", "pipe:1")
		pcmBytes, _ := genCmd.Output()

		httpReq, _ := http.NewRequest(http.MethodGet, gw.URL+"/ohos/audio/stream?codec=pcm&token=test-secret-token", nil)
		httpRes, err := http.DefaultClient.Do(httpReq)
		if err != nil || httpRes.StatusCode != 200 {
			t.Fatalf("HTTP chunked stream error: %v", err)
		}
		defer httpRes.Body.Close()

		time.Sleep(50 * time.Millisecond)
		pipeline.HandleSlimStreamStart(slimproto.StreamStartEvent{
			Codec:      "pcm",
			SampleRate: 44100,
			Channels:   2,
			Bits:       16,
			FFmpegArgs: []string{"-f", "s16le", "-ar", "44100", "-ac", "2"},
			Reader:     io.NopCloser(bytes.NewReader(pcmBytes)),
		})

		gotFrame, err := audio.ReadFrame(httpRes.Body)
		_ = httpRes.Body.Close()
		if err != nil {
			t.Fatalf("ReadFrame from HTTP stream failed: %v", err)
		}
		if gotFrame.Codec != audio.CodecControlFlush && gotFrame.Codec != audio.CodecPCMS16LE {
			t.Fatalf("unexpected HTTP stream frame: %+v", gotFrame)
		}
		pipeline.HandleSlimStreamStop("test_done")
	}

	// Bad codec returns 400
	badRes, _ := http.Get(gw.URL + "/ohos/audio/stream?codec=bogus&token=test-secret-token")
	if badRes.StatusCode != http.StatusBadRequest {
		t.Fatalf("expected 400 for bogus codec, got %d", badRes.StatusCode)
	}
	_ = badRes.Body.Close()

	// Verify ControlEvent.JSON() and request_flush over control WS
	if !strings.Contains(string(volEv.JSON()), `"volume":0.5`) {
		t.Fatalf("unexpected ControlEvent.JSON(): %s", string(volEv.JSON()))
	}
	_ = ctrlConn.WriteJSON(map[string]string{"type": "request_flush"})
	_, flushedRaw, err := streamConn.ReadMessage()
	if err != nil {
		t.Fatal(err)
	}
	flushedFrame, err := audio.ReadFrame(bytes.NewReader(flushedRaw))
	if err != nil || flushedFrame.Codec != audio.CodecControlFlush {
		t.Fatalf("expected CodecControlFlush frame, err=%v frame=%+v", err, flushedFrame)
	}

	_ = streamConn.Close()
	_ = ctrlConn.Close()
}

func TestAudioPipelineEnsurePipeCodec(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}

	genCmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=0.4",
		"-ac", "2", "-f", "s16le", "pipe:1")
	pcmBytes, err := genCmd.Output()
	if err != nil || len(pcmBytes) == 0 {
		t.Fatalf("failed to generate PCM input: %v", err)
	}

	cfg := config.Default()
	cfg.AudioSource = "pipe"
	cfg.DefaultCodec = "opus"
	hub := audio.NewHub()
	pipeline := NewAudioPipeline(cfg, hub)

	// No active pipe yet: EnsurePipeCodec is a safe no-op.
	pipeline.EnsurePipeCodec("pcm")

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	// Start pipe with default "opus" target.
	pr, pw := io.Pipe()
	done := make(chan struct{})
	go func() {
		defer close(done)
		pipeline.RunPipeStream(ctx, pr, []string{"-f", "s16le", "-ar", "48000", "-ac", "2"}, 48000, 2, 16)
	}()
	go func() {
		_, _ = pw.Write(pcmBytes)
	}()

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		pipeline.mu.Lock()
		running := pipeline.pipeRunning && pipeline.pipeTargets["opus"]
		pipeline.mu.Unlock()
		if running {
			break
		}
		time.Sleep(15 * time.Millisecond)
	}

	// Asking for an inactive codec cancels the continuous pipe so caller respawns with it;
	// asking for already-active "opus" leaves pipe running.
	pipeline.EnsurePipeCodec("opus")
	pipeline.EnsurePipeCodec("pcm")
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("expected EnsurePipeCodec('pcm') to cancel inactive pipe run")
	}
	_ = pw.Close()
}
