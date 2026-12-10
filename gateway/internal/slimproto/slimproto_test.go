package slimproto

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestProtocolBuildersAndParsers(t *testing.T) {
	mac, err := ParseMAC("02:42:ac:11:00:55")
	if err != nil {
		t.Fatal(err)
	}
	helo, err := BuildHelo(mac, "TestModel")
	if err != nil {
		t.Fatal(err)
	}
	if string(helo[:4]) != "HELO" {
		t.Fatalf("bad HELO tag: %q", string(helo[:4]))
	}
	if !bytes.Contains(helo, []byte("ModelName=TestModel")) {
		t.Fatalf("missing model name in HELO")
	}

	if _, err := ParseMAC("invalid"); err == nil {
		t.Fatal("expected error on invalid MAC")
	}
	if _, err := BuildFrame("BAD", nil); err == nil {
		t.Fatal("expected error on short tag")
	}
	if _, err := BuildStat("XX", 0, 0, 0, 0, 0); err == nil {
		t.Fatal("expected error on short stat tag")
	}

	// Parse captured real Roon Core strm 't' packet (24 bytes).
	strmRaw := []byte("t0p1321\x000\x000\x00\x00\x00\x00\x02\xdc\\#(\x00\x00\x00\x00")
	cmd, err := ParseStrm(strmRaw)
	if err != nil {
		t.Fatal(err)
	}
	if cmd.Command != 't' || cmd.ServerPort != 9000 || !cmd.ServerIP.Equal(net.IPv4zero) {
		t.Fatalf("unexpected strm parse: %+v", cmd)
	}
	codec, rate, ch, bits := cmd.AudioFormat()
	if codec != "pcm" || rate != 44100 || ch != 2 || bits != 16 {
		t.Fatalf("unexpected format: %s %d %d %d", codec, rate, ch, bits)
	}
	args := cmd.FFmpegInputArgs()
	if len(args) < 6 || args[1] != "s16le" || args[3] != "44100" {
		t.Fatalf("unexpected ffmpeg args: %v", args)
	}

	// Test FLAC strm format.
	flacStrm := make([]byte, 24)
	copy(flacStrm, "s0f?921")
	binary.BigEndian.PutUint16(flacStrm[18:20], 9000)
	flacStrm = append(flacStrm, []byte("GET /stream.flac HTTP/1.0\r\n\r\n")...)
	fcmd, err := ParseStrm(flacStrm)
	if err != nil {
		t.Fatal(err)
	}
	fc, fr, _, _ := fcmd.AudioFormat()
	if fc != "flac" || fr != 96000 || fcmd.FFmpegInputArgs()[1] != "flac" {
		t.Fatalf("unexpected flac cmd: %s %d %v", fc, fr, fcmd.FFmpegInputArgs())
	}

	// Test audg parsing.
	audg := make([]byte, 18)
	audg[8] = 1
	binary.BigEndian.PutUint32(audg[10:14], 32768)
	binary.BigEndian.PutUint32(audg[14:18], 65536)
	vu, err := ParseAudg(audg)
	if err != nil || !vu.DigitalVolume || vu.LeftGain != 0.5 || vu.RightGain != 1.0 {
		t.Fatalf("unexpected audg: %+v err=%v", vu, err)
	}
}

func TestClientEndToEndWithMockServer(t *testing.T) {
	// Mock HTTP audio stream server
	audioHTTP := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("MOCK_FLAC_PAYLOAD_BYTES"))
	}))
	defer audioHTTP.Close()
	_, portStr, _ := net.SplitHostPort(strings.TrimPrefix(audioHTTP.URL, "http://"))
	httpPort, _ := strconv.Atoi(portStr)

	// Mock SlimProto TCP server
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	_, slimPortStr, _ := net.SplitHostPort(ln.Addr().String())
	slimPort, _ := strconv.Atoi(slimPortStr)

	var (
		gotPayload []byte
		gotPaused  bool
		gotResumed bool
		gotVol     VolumeUpdate
		wg         sync.WaitGroup
		pauseCh    = make(chan struct{}, 2)
	)
	wg.Add(1)

	go func() {
		c, aErr := ln.Accept()
		if aErr != nil {
			return
		}
		defer c.Close()

		// Read HELO + SETD
		hdr := make([]byte, 8)
		for i := 0; i < 2; i++ {
			if _, err := io.ReadFull(c, hdr); err != nil {
				return
			}
			sz := binary.BigEndian.Uint32(hdr[4:8])
			b := make([]byte, sz)
			if _, err := io.ReadFull(c, b); err != nil {
				return
			}
		}

		sendDownlink := func(tag string, body []byte) {
			f := make([]byte, 2+4+len(body))
			binary.BigEndian.PutUint16(f[0:2], uint16(4+len(body)))
			copy(f[2:6], tag)
			copy(f[6:], body)
			_, _ = c.Write(f)
		}

		// Send setd request, audg, strm 's', strm 'p', strm 'u'
		sendDownlink("setd", []byte{0})

		audg := make([]byte, 18)
		audg[8] = 1
		binary.BigEndian.PutUint32(audg[10:14], 65536)
		binary.BigEndian.PutUint32(audg[14:18], 65536)
		sendDownlink("audg", audg)

		strm := make([]byte, 24)
		copy(strm, "s0f1421")
		binary.BigEndian.PutUint16(strm[18:20], uint16(httpPort))
		strm = append(strm, []byte("GET /stream.flac HTTP/1.0\r\n\r\n")...)
		sendDownlink("strm", strm)

		time.Sleep(50 * time.Millisecond)
		pause := make([]byte, 24)
		pause[0] = 'p'
		sendDownlink("strm", pause)
		unpause := make([]byte, 24)
		unpause[0] = 'u'
		sendDownlink("strm", unpause)
		ping := make([]byte, 24)
		ping[0] = 't'
		sendDownlink("strm", ping)
		stop := make([]byte, 24)
		stop[0] = 'q'
		sendDownlink("strm", stop)
		time.Sleep(50 * time.Millisecond)

		// Drain incoming STAT frames briefly
		buf := make([]byte, 512)
		_ = c.SetReadDeadline(time.Now().Add(200 * time.Millisecond))
		_, _ = c.Read(buf)
	}()

	var mu sync.Mutex
	cli, err := NewClient("127.0.0.1", slimPort, "HarmonyTest", "02:42:ac:11:00:55", Callbacks{
		OnStreamStart: func(ev StreamStartEvent) {
			defer wg.Done()
			b, _ := io.ReadAll(ev.Reader)
			_ = ev.Reader.Close()
			mu.Lock()
			gotPayload = b
			mu.Unlock()
		},
		OnPause: func(p bool) {
			mu.Lock()
			if p {
				gotPaused = true
			} else {
				gotResumed = true
			}
			mu.Unlock()
			select {
			case pauseCh <- struct{}{}:
			default:
			}
		},
		OnVolume: func(v VolumeUpdate) {
			mu.Lock()
			gotVol = v
			mu.Unlock()
		},
	})
	if err != nil {
		t.Fatal(err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	go func() { _ = cli.Run(ctx) }()

	wg.Wait()
	for i := 0; i < 2; i++ {
		select {
		case <-pauseCh:
		case <-time.After(1 * time.Second):
			t.Fatal("timed out waiting for pause/unpause callbacks")
		}
	}
	cancel()

	mu.Lock()
	defer mu.Unlock()
	if string(gotPayload) != "MOCK_FLAC_PAYLOAD_BYTES" {
		t.Fatalf("gotPayload = %q", string(gotPayload))
	}
	if !gotPaused || !gotResumed {
		t.Fatalf("expected pause and resume callbacks: paused=%v resumed=%v", gotPaused, gotResumed)
	}
	if gotVol.LeftGain != 1.0 || !gotVol.DigitalVolume {
		t.Fatalf("unexpected volume: %+v", gotVol)
	}

	// Verify additional strm formats (24-bit BE PCM, 32-bit LE PCM, MP3, Ogg, AAC, ALAC)
	for _, tc := range []struct {
		code    string
		wantC   string
		wantR   int
		wantB   int
		wantArg string
	}{
		{"s0p2920", "pcm", 96000, 24, "s24be"},
		{"s0p3:11", "pcm", 192000, 32, "s32le"},
		{"s0m?321", "mp3", 44100, 16, "mp3"},
		{"s0o?421", "ogg", 48000, 16, "ogg"},
		{"s0a?821", "aac", 24000, 16, "aac"},
		{"s0l0011", "alac", 11025, 8, "alac"},
		{"s0p1320", "pcm", 44100, 16, "s16be"},
	} {
		raw := make([]byte, 24)
		copy(raw, tc.code)
		c, err := ParseStrm(raw)
		if err != nil {
			t.Fatal(err)
		}
		gc, gr, _, gb := c.AudioFormat()
		if gc != tc.wantC || gr != tc.wantR || gb != tc.wantB || c.FFmpegInputArgs()[1] != tc.wantArg {
			t.Fatalf("%s: got (%s,%d,%d,%v) want (%s,%d,%d,%s)", tc.code, gc, gr, gb, c.FFmpegInputArgs(), tc.wantC, tc.wantR, tc.wantB, tc.wantArg)
		}
	}
	if _, err := ParseStrm([]byte("short")); err == nil {
		t.Fatal("expected error for short strm")
	}
	if _, err := ParseAudg([]byte("short")); err == nil {
		t.Fatal("expected error for short audg")
	}
}
