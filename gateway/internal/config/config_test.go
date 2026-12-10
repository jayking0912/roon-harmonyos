package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadDefaultsAndEnvOverride(t *testing.T) {
	tmp := t.TempDir()
	cfgPath := filepath.Join(tmp, "config.json")
	if err := os.WriteFile(cfgPath, []byte(`{"listen_addr":":9444","roon_core_host":"192.0.2.10","default_codec":"flac"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("ROON_OHOS_TOKEN", "secret-token-123")
	t.Setenv("ROON_HTTP_PORT", "9330")
	t.Setenv("ROON_OPUS_BITRATE", "192000")

	cfg, err := Load(cfgPath)
	if err != nil {
		t.Fatalf("Load failed: %v", err)
	}
	if cfg.ListenAddr != ":9444" {
		t.Fatalf("ListenAddr = %q", cfg.ListenAddr)
	}
	if cfg.AuthToken != "secret-token-123" {
		t.Fatalf("AuthToken = %q", cfg.AuthToken)
	}
	if cfg.RoonCoreHost != "192.0.2.10" || cfg.RoonHTTPPort != 9330 {
		t.Fatalf("core = %s:%d", cfg.RoonCoreHost, cfg.RoonHTTPPort)
	}
	if cfg.DefaultCodec != "flac" || cfg.OpusBitrate != 192000 {
		t.Fatalf("audio = %s @ %d", cfg.DefaultCodec, cfg.OpusBitrate)
	}
}

func TestValidateErrors(t *testing.T) {
	bad := []func(*Config){
		func(c *Config) { c.ListenAddr = "" },
		func(c *Config) { c.RoonHTTPPort = 0 },
		func(c *Config) { c.RoonSlimPort = 70000 },
		func(c *Config) { c.AudioSource = "invalid" },
		func(c *Config) { c.DefaultCodec = "mp3" },
		func(c *Config) { c.OpusBitrate = 1000 },
		func(c *Config) { c.ImageCacheMaxMB = -1 },
	}
	for i, mutate := range bad {
		cfg := Default()
		mutate(&cfg)
		if err := cfg.Validate(); err == nil {
			t.Fatalf("case %d: expected validation error, got nil", i)
		}
	}
}

func TestLoadAllEnvOverridesAndBadJSON(t *testing.T) {
	tmp := t.TempDir()
	badPath := filepath.Join(tmp, "bad.json")
	_ = os.WriteFile(badPath, []byte("{bad"), 0o600)
	if _, err := Load(badPath); err == nil {
		t.Fatal("expected error for malformed JSON")
	}

	t.Setenv("ROON_OHOS_LISTEN", ":9555")
	t.Setenv("ROON_CORE_HOST", "192.0.2.10")
	t.Setenv("ROON_SLIM_PORT", "3484")
	t.Setenv("ROON_AUDIO_SOURCE", "PIPE")
	t.Setenv("ROON_PLAYER_NAME", "CustomPlayer")
	t.Setenv("ROON_PLAYER_MAC", "00:11:22:33:44:55")
	t.Setenv("ROON_FFMPEG_BIN", "/opt/homebrew/bin/ffmpeg")
	t.Setenv("ROON_PIPE_COMMAND", "cat /dev/zero")
	t.Setenv("ROON_DATA_DIR", tmp)

	cfg, err := Load(filepath.Join(tmp, "missing.json"))
	if err != nil {
		t.Fatalf("Load missing file should succeed with defaults: %v", err)
	}
	if cfg.ListenAddr != ":9555" || cfg.RoonSlimPort != 3484 || cfg.AudioSource != "pipe" || cfg.PlayerName != "CustomPlayer" {
		t.Fatalf("unexpected env overrides: %+v", cfg)
	}
}

func TestEnsureAuthTokenPersistence(t *testing.T) {
	cfg := Default()
	cfg.DataDir = t.TempDir()
	tok1, err := cfg.EnsureAuthToken()
	if err != nil || len(tok1) < 16 {
		t.Fatalf("EnsureAuthToken #1 err=%v tok=%q", err, tok1)
	}
	cfg2 := Default()
	cfg2.DataDir = cfg.DataDir
	tok2, err := cfg2.EnsureAuthToken()
	if err != nil || tok2 != tok1 {
		t.Fatalf("EnsureAuthToken #2 err=%v tok2=%q want=%q", err, tok2, tok1)
	}
}
