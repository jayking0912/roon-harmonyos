package server

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
	"github.com/roon-harmonyos/gateway/internal/audio"
	"github.com/roon-harmonyos/gateway/internal/config"
	"github.com/roon-harmonyos/gateway/internal/moo"
)

const GatewayVersion = "0.1.0"

// ManifestResponse is returned by GET /ohos/manifest.
type ManifestResponse struct {
	GatewayVersion  string       `json:"gateway_version"`
	Core            moo.CoreMeta `json:"core"`
	CoreOnline      bool         `json:"core_online"`
	PlayerName      string       `json:"player_name"`
	AudioSource     string       `json:"audio_source"`
	DefaultCodec    string       `json:"default_codec"`
	SupportedCodecs []string     `json:"supported_codecs"`
	StreamEpoch     uint32       `json:"stream_epoch"`
	Endpoints       struct {
		MooWS        string `json:"moo_ws"`
		ImagePrefix  string `json:"image_prefix"`
		AudioControl string `json:"audio_control_ws"`
		AudioStream  string `json:"audio_stream"`
	} `json:"endpoints"`
}

// Server exposes the authenticated HarmonyOS companion HTTP/WebSocket API.
type Server struct {
	cfg      config.Config
	hub      *audio.Hub
	pipeline *AudioPipeline
	images   *ImageProxy
	upgrader websocket.Upgrader
	handler  http.Handler

	probeFn func(ctx context.Context, host string, port int) (moo.CoreMeta, error)
}

// New constructs a Server ready to serve HTTP/WebSocket traffic.
func New(cfg config.Config, hub *audio.Hub, pipeline *AudioPipeline) *Server {
	coreBase := fmt.Sprintf("http://%s:%d", cfg.RoonCoreHost, cfg.RoonHTTPPort)
	imgCacheDir := ""
	if cfg.DataDir != "" {
		imgCacheDir = filepath.Join(cfg.DataDir, "image_cache")
	}

	s := &Server{
		cfg:      cfg,
		hub:      hub,
		pipeline: pipeline,
		images:   NewImageProxy(coreBase, imgCacheDir, cfg.ImageCacheMaxMB),
		upgrader: websocket.Upgrader{
			CheckOrigin: func(r *http.Request) bool { return true },
		},
		probeFn: moo.ProbeInfo,
	}

	authedMux := http.NewServeMux()
	authedMux.HandleFunc("/ohos/manifest", s.handleManifest)
	authedMux.HandleFunc("/ohos/lyrics", s.handleLyrics)
	authedMux.HandleFunc("/api", s.handleMooProxy)
	authedMux.Handle("/api/image/", s.images)
	authedMux.HandleFunc("/ohos/audio/control", s.handleAudioControl)
	authedMux.HandleFunc("/ohos/audio/stream", s.handleAudioStream)

	root := http.NewServeMux()
	root.HandleFunc("/healthz", s.handleHealthz)
	root.Handle("/", AuthMiddleware(cfg.AuthToken, authedMux))
	s.handler = root
	return s
}

// Handler returns the root http.Handler (with healthz & auth middleware).
func (s *Server) Handler() http.Handler {
	return s.handler
}

func (s *Server) handleHealthz(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"status": "ok",
		"stats":  s.hub.Stats(),
	})
}

func (s *Server) handleManifest(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()

	meta, err := s.probeFn(ctx, s.cfg.RoonCoreHost, s.cfg.RoonHTTPPort)
	online := err == nil

	resp := ManifestResponse{
		GatewayVersion:  GatewayVersion,
		Core:            meta,
		CoreOnline:      online,
		PlayerName:      s.cfg.PlayerName,
		AudioSource:     s.cfg.AudioSource,
		DefaultCodec:    s.cfg.DefaultCodec,
		SupportedCodecs: []string{"opus", "flac", "pcm"},
		StreamEpoch:     s.hub.CurrentEpoch(),
	}
	resp.Endpoints.MooWS = "/api"
	resp.Endpoints.ImagePrefix = "/api/image/"
	resp.Endpoints.AudioControl = "/ohos/audio/control"
	resp.Endpoints.AudioStream = "/ohos/audio/stream"

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(resp)
}

// handleMooProxy upgrades client WS and bridges bidirectional MOO/1 messages to Roon Core /api.
func (s *Server) handleMooProxy(w http.ResponseWriter, r *http.Request) {
	upstreamURL := url.URL{
		Scheme: "ws",
		Host:   fmt.Sprintf("%s:%d", s.cfg.RoonCoreHost, s.cfg.RoonHTTPPort),
		Path:   "/api",
	}
	dialer := websocket.Dialer{HandshakeTimeout: 5 * time.Second}
	upConn, _, err := dialer.DialContext(r.Context(), upstreamURL.String(), nil)
	if err != nil {
		http.Error(w, fmt.Sprintf("dial core WS failed: %v", err), http.StatusBadGateway)
		return
	}
	defer upConn.Close()

	downConn, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer downConn.Close()

	var wg sync.WaitGroup
	wg.Add(2)

	pump := func(dst, src *websocket.Conn) {
		defer wg.Done()
		for {
			mt, data, rErr := src.ReadMessage()
			if rErr != nil {
				_ = dst.WriteControl(websocket.CloseMessage,
					websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""),
					time.Now().Add(time.Second))
				_ = dst.Close()
				return
			}
			if wErr := dst.WriteMessage(mt, data); wErr != nil {
				return
			}
		}
	}

	go pump(upConn, downConn)
	go pump(downConn, upConn)
	wg.Wait()
}

func (s *Server) handleAudioControl(w http.ResponseWriter, r *http.Request) {
	conn, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer conn.Close()

	ch, unsub := s.pipeline.SubscribeControl()
	defer unsub()

	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			_, raw, rErr := conn.ReadMessage()
			if rErr != nil {
				return
			}
			var msg struct {
				Type string `json:"type"`
			}
			if json.Unmarshal(raw, &msg) != nil {
				continue
			}
			if msg.Type == "request_flush" {
				s.pipeline.RequestFlush()
			}
		}
	}()

	for {
		select {
		case <-done:
			return
		case ev, ok := <-ch:
			if !ok {
				return
			}
			_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
			if err := conn.WriteJSON(ev); err != nil {
				return
			}
		}
	}
}

func (s *Server) handleAudioStream(w http.ResponseWriter, r *http.Request) {
	codec := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("codec")))
	switch codec {
	case "opus", "flac", "pcm":
	case "":
		codec = s.cfg.DefaultCodec
	default:
		http.Error(w, "unsupported codec (want opus|flac|pcm)", http.StatusBadRequest)
		return
	}

	sub, unsub := s.hub.Subscribe(codec, 256)
	defer unsub()
	s.pipeline.EnsurePipeCodec(codec)

	if websocket.IsWebSocketUpgrade(r) {
		conn, err := s.upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer conn.Close()

		readDone := make(chan struct{})
		go func() {
			defer close(readDone)
			for {
				if _, _, err := conn.ReadMessage(); err != nil {
					return
				}
			}
		}()

		for {
			select {
			case <-readDone:
				return
			case <-r.Context().Done():
				return
			case frame, ok := <-sub.Ch:
				if !ok {
					return
				}
				_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
				if err := conn.WriteMessage(websocket.BinaryMessage, frame.Marshal()); err != nil {
					return
				}
			}
		}
	}

	// HTTP chunked binary stream fallback.
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)
	flusher, canFlush := w.(http.Flusher)
	if canFlush {
		flusher.Flush()
	}

	for {
		select {
		case <-r.Context().Done():
			return
		case frame, ok := <-sub.Ch:
			if !ok {
				return
			}
			if _, err := w.Write(frame.Marshal()); err != nil {
				return
			}
			if canFlush {
				flusher.Flush()
			}
		}
	}
}
