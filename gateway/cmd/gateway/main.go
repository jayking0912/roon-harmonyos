package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net/http"
	"os/exec"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/roon-harmonyos/gateway/internal/audio"
	"github.com/roon-harmonyos/gateway/internal/config"
	"github.com/roon-harmonyos/gateway/internal/moo"
	"github.com/roon-harmonyos/gateway/internal/server"
	"github.com/roon-harmonyos/gateway/internal/slimproto"
	"github.com/roon-harmonyos/gateway/internal/sood"
)

func main() {
	cfgPath := flag.String("config", "", "optional path to JSON config file")
	flag.Parse()

	cfg, err := config.Load(*cfgPath)
	if err != nil {
		log.Fatalf("[gateway] config error: %v", err)
	}
	if _, err := cfg.EnsureAuthToken(); err != nil {
		log.Fatalf("[gateway] auth token setup failed: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	// Auto-discover Roon Core on LAN via SOOD if roon_core_host is unset.
	if strings.TrimSpace(cfg.RoonCoreHost) == "" {
		log.Printf("[gateway] ROON_CORE_HOST not set, running SOOD discovery...")
		dCtx, cancel := context.WithTimeout(ctx, time.Duration(cfg.DiscoveryTimeout)*time.Second)
		cores, dErr := sood.DiscoverCores(dCtx, time.Duration(cfg.DiscoveryTimeout)*time.Second)
		cancel()
		if dErr != nil || len(cores) == 0 {
			log.Fatalf("[gateway] SOOD found no Roon Core (%v); set ROON_CORE_HOST explicitly", dErr)
		}
		cfg.RoonCoreHost = cores[0].Host
		if cores[0].HTTPPort > 0 {
			cfg.RoonHTTPPort = cores[0].HTTPPort
		}
		log.Printf("[gateway] discovered Roon Core %q (%s) at %s:%d",
			cores[0].Name, cores[0].DisplayVersion, cfg.RoonCoreHost, cfg.RoonHTTPPort)
	}

	// Probe MOO/1 metadata once for startup diagnostics.
	pCtx, pCancel := context.WithTimeout(ctx, 3*time.Second)
	if meta, pErr := moo.ProbeInfo(pCtx, cfg.RoonCoreHost, cfg.RoonHTTPPort); pErr == nil {
		log.Printf("[gateway] connected core metadata: %s (%s)", meta.DisplayName, meta.DisplayVersion)
	} else {
		log.Printf("[gateway] warning: core MOO/1 probe failed: %v", pErr)
	}
	pCancel()

	hub := audio.NewHub()
	pipeline := server.NewAudioPipeline(cfg, hub)

	switch cfg.AudioSource {
	case "slimproto":
		slimCli, err := slimproto.NewClient(cfg.RoonCoreHost, cfg.RoonSlimPort, cfg.PlayerName, cfg.PlayerMAC, slimproto.Callbacks{
			OnStreamStart: pipeline.HandleSlimStreamStart,
			OnStreamStop:  pipeline.HandleSlimStreamStop,
			OnPause:       pipeline.HandlePause,
			OnVolume:      pipeline.HandleVolume,
		})
		if err != nil {
			log.Fatalf("[gateway] slimproto init failed: %v", err)
		}
		go func() {
			if rErr := slimCli.Run(ctx); rErr != nil && !errors.Is(rErr, context.Canceled) {
				log.Printf("[slimproto] exited: %v", rErr)
			}
		}()
	case "pipe":
		if strings.TrimSpace(cfg.PipeCommand) == "" {
			log.Fatal("[gateway] audio_source=pipe requires pipe_command (ROON_PIPE_COMMAND)")
		}
		go runPipeSource(ctx, cfg, pipeline)
	case "none":
		log.Printf("[gateway] audio_source=none (remote control & image proxy only)")
	}

	srv := server.New(cfg, hub, pipeline)
	httpSrv := &http.Server{
		Addr:              cfg.ListenAddr,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		<-ctx.Done()
		pipeline.StopActive()
		sCtx, sCancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer sCancel()
		_ = httpSrv.Shutdown(sCtx)
	}()

	log.Printf("[gateway] listening on %s (core=%s:%d, audio_source=%s, token stored in %s/gateway-token)",
		cfg.ListenAddr, cfg.RoonCoreHost, cfg.RoonHTTPPort, cfg.AudioSource, cfg.DataDir)
	if err := httpSrv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("[gateway] http listen failed: %v", err)
	}
}

func runPipeSource(ctx context.Context, cfg config.Config, pipeline *server.AudioPipeline) {
	for ctx.Err() == nil {
		cmd := exec.CommandContext(ctx, "sh", "-c", cfg.PipeCommand)
		stdout, err := cmd.StdoutPipe()
		if err != nil {
			time.Sleep(2 * time.Second)
			continue
		}
		if err := cmd.Start(); err != nil {
			log.Printf("[pipe] start failed: %v", err)
			time.Sleep(2 * time.Second)
			continue
		}
		pipeline.RunPipeStream(ctx, stdout, []string{"-f", "s16le", "-ar", "48000", "-ac", "2"}, 48000, 2, 16)
		_ = cmd.Wait()
		if ctx.Err() == nil {
			time.Sleep(150 * time.Millisecond)
		}
	}
}
