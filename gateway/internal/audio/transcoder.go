package audio

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strconv"
	"sync"
)

// TranscodeOptions configures an ffmpeg transcoding stream.
type TranscodeOptions struct {
	FFmpegBin   string
	InputArgs   []string // e.g. ["-f", "flac"] or ["-f", "s16le", "-ar", "44100", "-ac", "2"]
	TargetCodec string   // "opus" | "flac" | "pcm"
	OpusBitrate int
	SampleRate  int
	Channels    int
	Bits        int
}

// RunTranscode reads raw audio from src, transcodes via ffmpeg (or passes through PCM),
// and publishes ROHA frames to hub for the configured TargetCodec until EOF or ctx cancellation.
func RunTranscode(ctx context.Context, src io.Reader, opts TranscodeOptions, hub *Hub) error {
	if opts.FFmpegBin == "" {
		opts.FFmpegBin = "ffmpeg"
	}
	if opts.OpusBitrate <= 0 {
		opts.OpusBitrate = 256000
	}
	if opts.Channels <= 0 {
		opts.Channels = 2
	}
	if opts.SampleRate <= 0 {
		opts.SampleRate = 48000
	}

	args := []string{"-hide_banner", "-loglevel", "error"}
	args = append(args, opts.InputArgs...)
	args = append(args, "-i", "pipe:0")

	switch opts.TargetCodec {
	case "opus":
		args = append(args,
			"-c:a", "libopus",
			"-b:a", strconv.Itoa(opts.OpusBitrate),
			"-ar", "48000",
			"-ac", strconv.Itoa(opts.Channels),
			"-application", "audio",
			"-frame_duration", "20",
			"-vbr", "on",
			"-f", "ogg",
			"pipe:1",
		)
	case "flac":
		args = append(args,
			"-c:a", "flac",
			"-compression_level", "3",
			"-ac", strconv.Itoa(opts.Channels),
			"-f", "flac",
			"pipe:1",
		)
	case "pcm":
		args = append(args,
			"-c:a", "pcm_s16le",
			"-ar", strconv.Itoa(opts.SampleRate),
			"-ac", strconv.Itoa(opts.Channels),
			"-f", "s16le",
			"pipe:1",
		)
	default:
		return fmt.Errorf("unsupported target codec %q", opts.TargetCodec)
	}

	cmd := exec.CommandContext(ctx, opts.FFmpegBin, args...)
	cmd.Stdin = src
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	var stderrBuf limitedBuffer
	cmd.Stderr = &stderrBuf

	if err := cmd.Start(); err != nil {
		return fmt.Errorf("start ffmpeg: %w", err)
	}

	var readErr error
	switch opts.TargetCodec {
	case "opus":
		readErr = ReadOggOpusPackets(stdout, func(pkt OggPacket) error {
			codec := CodecOpusPkt
			if pkt.IsCSD {
				codec = CodecOpusCSD
			}
			hub.Publish("opus", Frame{
				Codec:         codec,
				Channels:      uint8(opts.Channels),
				BitsPerSample: 16,
				SampleRate:    48000,
				Payload:       pkt.Data,
			}, pkt.IsCSD)
			return nil
		})
	case "flac":
		buf := make([]byte, 16*1024)
		first := true
		for {
			n, rErr := stdout.Read(buf)
			if n > 0 {
				p := make([]byte, n)
				copy(p, buf[:n])
				hub.Publish("flac", Frame{
					Codec:         CodecFLAC,
					Channels:      uint8(opts.Channels),
					BitsPerSample: uint8(maxInt(opts.Bits, 16)),
					SampleRate:    uint32(opts.SampleRate),
					Payload:       p,
				}, first)
				first = false
			}
			if rErr != nil {
				if !errors.Is(rErr, io.EOF) {
					readErr = rErr
				}
				break
			}
		}
	case "pcm":
		// 20ms PCM frames for smooth delivery
		chunkSize := (opts.SampleRate / 50) * opts.Channels * 2
		if chunkSize <= 0 {
			chunkSize = 3840
		}
		buf := make([]byte, chunkSize)
		for {
			n, rErr := io.ReadFull(stdout, buf)
			if n > 0 {
				p := make([]byte, n)
				copy(p, buf[:n])
				hub.Publish("pcm", Frame{
					Codec:         CodecPCMS16LE,
					Channels:      uint8(opts.Channels),
					BitsPerSample: 16,
					SampleRate:    uint32(opts.SampleRate),
					Payload:       p,
				}, false)
			}
			if rErr != nil {
				if !errors.Is(rErr, io.EOF) && !errors.Is(rErr, io.ErrUnexpectedEOF) {
					readErr = rErr
				}
				break
			}
		}
	}

	waitErr := cmd.Wait()
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if readErr != nil {
		return readErr
	}
	if waitErr != nil {
		return fmt.Errorf("ffmpeg failed (%v): %s", waitErr, stderrBuf.String())
	}
	return nil
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

type limitedBuffer struct {
	mu  sync.Mutex
	buf []byte
}

func (l *limitedBuffer) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if len(l.buf) < 4096 {
		rem := 4096 - len(l.buf)
		if len(p) < rem {
			rem = len(p)
		}
		l.buf = append(l.buf, p[:rem]...)
	}
	return len(p), nil
}

func (l *limitedBuffer) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return string(l.buf)
}
