package config

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// Config holds runtime settings for the Roon-OHOS companion gateway.
type Config struct {
	ListenAddr       string `json:"listen_addr"`
	AuthToken        string `json:"auth_token"`
	RoonCoreHost     string `json:"roon_core_host"`
	RoonHTTPPort     int    `json:"roon_http_port"`
	RoonSlimPort     int    `json:"roon_slim_port"`
	AudioSource      string `json:"audio_source"` // "slimproto" | "pipe" | "alsa"
	PlayerName       string `json:"player_name"`
	PlayerMAC        string `json:"player_mac"`
	DefaultCodec     string `json:"default_codec"` // "opus" | "flac" | "pcm"
	OpusBitrate      int    `json:"opus_bitrate"`
	FFmpegBin        string `json:"ffmpeg_bin"`
	PipeCommand      string `json:"pipe_command"`
	DataDir          string `json:"data_dir"`
	ImageCacheMaxMB  int    `json:"image_cache_max_mb"`
	DiscoveryTimeout int    `json:"discovery_timeout_sec"`
}

// Default returns sensible baseline defaults for the companion gateway.
func Default() Config {
	return Config{
		ListenAddr:       ":9400",
		RoonHTTPPort:     9100,
		RoonSlimPort:     3483,
		AudioSource:      "slimproto",
		PlayerName:       "HarmonyOS Gateway",
		PlayerMAC:        "02:42:ac:11:00:55",
		DefaultCodec:     "opus",
		OpusBitrate:      256000,
		FFmpegBin:        "ffmpeg",
		DataDir:          "./data",
		ImageCacheMaxMB:  256,
		DiscoveryTimeout: 3,
	}
}

// Load reads configuration from optional JSON path, then overlays environment variables.
func Load(path string) (Config, error) {
	cfg := Default()
	if path != "" {
		raw, err := os.ReadFile(path)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				return Config{}, fmt.Errorf("read config %q: %w", path, err)
			}
		} else if err := json.Unmarshal(raw, &cfg); err != nil {
			return Config{}, fmt.Errorf("parse config %q: %w", path, err)
		}
	}

	applyEnv(&cfg)

	if err := cfg.Validate(); err != nil {
		return Config{}, err
	}
	return cfg, nil
}

func applyEnv(cfg *Config) {
	if v := strings.TrimSpace(os.Getenv("ROON_OHOS_LISTEN")); v != "" {
		cfg.ListenAddr = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_OHOS_TOKEN")); v != "" {
		cfg.AuthToken = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_CORE_HOST")); v != "" {
		cfg.RoonCoreHost = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_HTTP_PORT")); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			cfg.RoonHTTPPort = n
		}
	}
	if v := strings.TrimSpace(os.Getenv("ROON_SLIM_PORT")); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			cfg.RoonSlimPort = n
		}
	}
	if v := strings.TrimSpace(os.Getenv("ROON_AUDIO_SOURCE")); v != "" {
		cfg.AudioSource = strings.ToLower(v)
	}
	if v := strings.TrimSpace(os.Getenv("ROON_PLAYER_NAME")); v != "" {
		cfg.PlayerName = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_PLAYER_MAC")); v != "" {
		cfg.PlayerMAC = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_DEFAULT_CODEC")); v != "" {
		cfg.DefaultCodec = strings.ToLower(v)
	}
	if v := strings.TrimSpace(os.Getenv("ROON_OPUS_BITRATE")); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			cfg.OpusBitrate = n
		}
	}
	if v := strings.TrimSpace(os.Getenv("ROON_FFMPEG_BIN")); v != "" {
		cfg.FFmpegBin = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_PIPE_COMMAND")); v != "" {
		cfg.PipeCommand = v
	}
	if v := strings.TrimSpace(os.Getenv("ROON_DATA_DIR")); v != "" {
		cfg.DataDir = v
	}
}

// Validate checks mandatory ranges and enum fields.
func (c Config) Validate() error {
	if strings.TrimSpace(c.ListenAddr) == "" {
		return errors.New("listen_addr must not be empty")
	}
	if c.RoonHTTPPort <= 0 || c.RoonHTTPPort > 65535 {
		return fmt.Errorf("invalid roon_http_port: %d", c.RoonHTTPPort)
	}
	if c.RoonSlimPort <= 0 || c.RoonSlimPort > 65535 {
		return fmt.Errorf("invalid roon_slim_port: %d", c.RoonSlimPort)
	}
	switch c.AudioSource {
	case "slimproto", "pipe", "none":
	default:
		return fmt.Errorf("unsupported audio_source %q (want slimproto|pipe|none)", c.AudioSource)
	}
	switch c.DefaultCodec {
	case "opus", "flac", "pcm":
	default:
		return fmt.Errorf("unsupported default_codec %q (want opus|flac|pcm)", c.DefaultCodec)
	}
	if c.OpusBitrate < 16000 || c.OpusBitrate > 510000 {
		return fmt.Errorf("opus_bitrate out of range [16000,510000]: %d", c.OpusBitrate)
	}
	if c.ImageCacheMaxMB < 0 {
		return fmt.Errorf("image_cache_max_mb must be >= 0")
	}
	return nil
}

// EnsureAuthToken returns the configured token or generates and persists one under DataDir.
func (c *Config) EnsureAuthToken() (string, error) {
	if strings.TrimSpace(c.AuthToken) != "" {
		return c.AuthToken, nil
	}
	if err := os.MkdirAll(c.DataDir, 0o700); err != nil {
		return "", fmt.Errorf("mkdir data_dir: %w", err)
	}
	tokenFile := filepath.Join(c.DataDir, "gateway-token")
	if b, err := os.ReadFile(tokenFile); err == nil {
		tok := strings.TrimSpace(string(b))
		if tok != "" {
			c.AuthToken = tok
			return tok, nil
		}
	}
	buf := make([]byte, 24)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("generate token: %w", err)
	}
	tok := "rohos_" + hex.EncodeToString(buf)
	if err := os.WriteFile(tokenFile, []byte(tok+"\n"), 0o600); err != nil {
		return "", fmt.Errorf("persist token: %w", err)
	}
	c.AuthToken = tok
	return tok, nil
}
