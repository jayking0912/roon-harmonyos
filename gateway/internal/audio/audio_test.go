package audio

import (
	"bytes"
	"context"
	"os/exec"
	"testing"
	"time"
)

func TestFrameMarshalAndRead(t *testing.T) {
	f := Frame{
		Codec:         CodecOpusPkt,
		Channels:      2,
		BitsPerSample: 16,
		SampleRate:    48000,
		StreamEpoch:   42,
		Sequence:      99,
		Payload:       []byte{1, 2, 3, 4, 5},
	}
	raw := f.Marshal()
	if len(raw) != HeaderSize+5 {
		t.Fatalf("len = %d", len(raw))
	}
	parsedHdr, plen, err := ParseHeader(raw[:HeaderSize])
	if err != nil || plen != 5 || parsedHdr.StreamEpoch != 42 {
		t.Fatalf("ParseHeader err=%v plen=%d hdr=%+v", err, plen, parsedHdr)
	}
	got, err := ReadFrame(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	if got.Codec != CodecOpusPkt || got.SampleRate != 48000 || got.Sequence != 99 || !bytes.Equal(got.Payload, f.Payload) {
		t.Fatalf("ReadFrame mismatch: %+v", got)
	}

	if _, err := ReadFrame(bytes.NewReader([]byte("BAD_HEADER_BYTES_1234567"))); err == nil {
		t.Fatal("expected error for bad magic")
	}
}

func TestHubPublishFlushAndLateSubscriberCSD(t *testing.T) {
	hub := NewHub()
	csd := Frame{Codec: CodecOpusCSD, Channels: 2, BitsPerSample: 16, SampleRate: 48000, Payload: []byte("OpusHead...")}
	hub.Publish("opus", csd, true)

	sub, cancel := hub.Subscribe("opus", 8)
	defer cancel()
	if !hub.HasSubscribers("opus") || hub.HasSubscribers("flac") {
		t.Fatalf("unexpected HasSubscribers state")
	}

	select {
	case got := <-sub.Ch:
		if got.Codec != CodecOpusCSD || got.StreamEpoch != 1 {
			t.Fatalf("expected CSD replay, got %+v", got)
		}
	case <-time.After(200 * time.Millisecond):
		t.Fatal("timed out waiting for CSD replay")
	}

	pkt := Frame{Codec: CodecOpusPkt, Payload: []byte("pkt1")}
	hub.Publish("opus", pkt, false)
	<-sub.Ch

	newEpoch := hub.Flush()
	if newEpoch != 2 {
		t.Fatalf("Flush epoch = %d, want 2", newEpoch)
	}
	select {
	case fl := <-sub.Ch:
		if fl.Codec != CodecControlFlush || fl.StreamEpoch != 2 {
			t.Fatalf("expected flush frame, got %+v", fl)
		}
	case <-time.After(200 * time.Millisecond):
		t.Fatal("timed out waiting for flush frame")
	}
}

func TestRealFFmpegTranscodeOpusAndPCM(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	// Generate 0.3s 44.1kHz stereo sine PCM in memory using ffmpeg.
	genCmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=0.3",
		"-ac", "2", "-f", "s16le", "pipe:1")
	pcmData, err := genCmd.Output()
	if err != nil || len(pcmData) == 0 {
		t.Fatalf("generate test PCM failed: %v", err)
	}

	// 1. Transcode PCM -> Opus packets
	hubOpus := NewHub()
	subOpus, cancelOpus := hubOpus.Subscribe("opus", 256)
	defer cancelOpus()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	err = RunTranscode(ctx, bytes.NewReader(pcmData), TranscodeOptions{
		InputArgs:   []string{"-f", "s16le", "-ar", "44100", "-ac", "2"},
		TargetCodec: "opus",
		OpusBitrate: 128000,
		SampleRate:  44100,
		Channels:    2,
	}, hubOpus)
	if err != nil {
		t.Fatalf("RunTranscode opus failed: %v", err)
	}
	var csdCount, pktCount int
	for len(subOpus.Ch) > 0 {
		f := <-subOpus.Ch
		if f.Codec == CodecOpusCSD {
			csdCount++
			ch, sr := ParseOpusHeadChannelsSampleRate(f.Payload)
			if ch != 2 || sr != 48000 {
				t.Fatalf("bad OpusHead parsed ch=%d sr=%d", ch, sr)
			}
		} else if f.Codec == CodecOpusPkt {
			pktCount++
		}
	}
	if csdCount != 1 || pktCount < 10 {
		t.Fatalf("unexpected opus frame counts: csd=%d pkt=%d", csdCount, pktCount)
	}

	// 2. Transcode PCM -> FLAC
	hubFlac := NewHub()
	subFlac, cancelFlac := hubFlac.Subscribe("flac", 64)
	defer cancelFlac()
	err = RunTranscode(ctx, bytes.NewReader(pcmData), TranscodeOptions{
		InputArgs:   []string{"-f", "s16le", "-ar", "44100", "-ac", "2"},
		TargetCodec: "flac",
		SampleRate:  44100,
		Channels:    2,
		Bits:        16,
	}, hubFlac)
	if err != nil {
		t.Fatalf("RunTranscode flac failed: %v", err)
	}
	if len(subFlac.Ch) == 0 {
		t.Fatal("expected FLAC frames")
	}
	firstFlac := <-subFlac.Ch
	if !bytes.HasPrefix(firstFlac.Payload, []byte("fLaC")) {
		t.Fatalf("expected fLaC header, got %q", firstFlac.Payload[:min(4, len(firstFlac.Payload))])
	}

	// 3. Transcode PCM -> PCM_S16LE
	hubPCM := NewHub()
	subPCM, cancelPCM := hubPCM.Subscribe("pcm", 64)
	defer cancelPCM()
	err = RunTranscode(ctx, bytes.NewReader(pcmData), TranscodeOptions{
		InputArgs:   []string{"-f", "s16le", "-ar", "44100", "-ac", "2"},
		TargetCodec: "pcm",
		SampleRate:  44100,
		Channels:    2,
		Bits:        16,
	}, hubPCM)
	if err != nil {
		t.Fatalf("RunTranscode pcm failed: %v", err)
	}
	if len(subPCM.Ch) < 5 {
		t.Fatalf("expected >=5 PCM frames, got %d", len(subPCM.Ch))
	}
	pcmFrame := <-subPCM.Ch
	if pcmFrame.Codec != CodecPCMS16LE || pcmFrame.SampleRate != 44100 {
		t.Fatalf("unexpected PCM frame: %+v", pcmFrame)
	}

	// Verify Codec.String(), Stats(), ParseOpusHead fallback, and error paths
	if CodecPCMS16LE.String() != "pcm_s16le" || CodecOpusCSD.String() != "opus_csd" || Codec(99).String() != "unknown(99)" {
		t.Fatalf("unexpected Codec.String()")
	}
	st := hubPCM.Stats()
	if st.Subscribers != 1 || st.BytesSent == 0 {
		t.Fatalf("unexpected hub stats: %+v", st)
	}
	ch, sr := ParseOpusHeadChannelsSampleRate([]byte("bad"))
	if ch != 2 || sr != 48000 {
		t.Fatalf("unexpected fallback ch=%d sr=%d", ch, sr)
	}
	if err := RunTranscode(ctx, bytes.NewReader(nil), TranscodeOptions{TargetCodec: "bad"}, hubPCM); err == nil {
		t.Fatal("expected error for invalid TargetCodec")
	}
	if err := ReadOggOpusPackets(bytes.NewReader([]byte("BAD_OGG_PAGE_HEADER_27BYTES")), func(OggPacket) error { return nil }); err == nil {
		t.Fatal("expected error on bad OggS header")
	}
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}
