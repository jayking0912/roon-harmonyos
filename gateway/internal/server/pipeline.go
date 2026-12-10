package server

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"sync"

	"github.com/roon-harmonyos/gateway/internal/audio"
	"github.com/roon-harmonyos/gateway/internal/config"
	"github.com/roon-harmonyos/gateway/internal/slimproto"
)

// ControlEvent is pushed over /ohos/audio/control WebSockets.
type ControlEvent struct {
	Type       string  `json:"type"`
	Epoch      uint32  `json:"epoch"`
	Paused     bool    `json:"paused"`
	Volume     float64 `json:"volume"`
	Codec      string  `json:"codec,omitempty"`
	SampleRate int     `json:"sample_rate,omitempty"`
	Channels   int     `json:"channels,omitempty"`
	Bits       int     `json:"bits,omitempty"`
}

// AudioPipeline connects an audio source (SlimProto or external pipe) to ffmpeg transcoders
// and the audio.Hub while notifying control subscribers of state/epoch changes.
type AudioPipeline struct {
	cfg config.Config
	hub *audio.Hub

	mu              sync.Mutex
	cancelRun       context.CancelFunc
	cancelPipe      context.CancelFunc
	pipeRunning     bool
	pipeTargets     map[string]bool
	paused          bool
	volume          float64
	lastFormat      ControlEvent

	ctrlMu   sync.Mutex
	ctrlSubs map[chan ControlEvent]struct{}
}

// NewAudioPipeline builds a pipeline coordinator.
func NewAudioPipeline(cfg config.Config, hub *audio.Hub) *AudioPipeline {
	return &AudioPipeline{
		cfg:      cfg,
		hub:      hub,
		volume:   1.0,
		ctrlSubs: make(map[chan ControlEvent]struct{}),
	}
}

// SubscribeControl registers a channel receiving ControlEvents.
func (p *AudioPipeline) SubscribeControl() (chan ControlEvent, func()) {
	ch := make(chan ControlEvent, 16)
	p.ctrlMu.Lock()
	p.ctrlSubs[ch] = struct{}{}
	p.ctrlMu.Unlock()

	ch <- p.CurrentState()
	return ch, func() {
		p.ctrlMu.Lock()
		if _, ok := p.ctrlSubs[ch]; ok {
			delete(p.ctrlSubs, ch)
			close(ch)
		}
		p.ctrlMu.Unlock()
	}
}

// CurrentState returns the latest snapshot.
func (p *AudioPipeline) CurrentState() ControlEvent {
	p.mu.Lock()
	defer p.mu.Unlock()
	st := p.lastFormat
	st.Type = "state"
	st.Epoch = p.hub.CurrentEpoch()
	st.Paused = p.paused
	st.Volume = p.volume
	return st
}

func (p *AudioPipeline) broadcastControl(ev ControlEvent) {
	p.ctrlMu.Lock()
	defer p.ctrlMu.Unlock()
	for ch := range p.ctrlSubs {
		select {
		case ch <- ev:
		default:
		}
	}
}

// HandleSlimStreamStart wires a SlimProto audio stream into active transcoder workers.
func (p *AudioPipeline) HandleSlimStreamStart(ev slimproto.StreamStartEvent) {
	p.StopActive()
	epoch := p.hub.Flush()

	ctx, cancel := context.WithCancel(context.Background())
	p.mu.Lock()
	p.cancelRun = cancel
	p.paused = false
	p.lastFormat = ControlEvent{
		Type:       "format",
		Epoch:      epoch,
		Codec:      ev.Codec,
		SampleRate: ev.SampleRate,
		Channels:   ev.Channels,
		Bits:       ev.Bits,
		Volume:     p.volume,
	}
	snap := p.lastFormat
	p.mu.Unlock()

	p.broadcastControl(snap)

	go p.fanOutAndTranscode(ctx, ev.Reader, ev.FFmpegArgs, ev.SampleRate, ev.Channels, ev.Bits)
}

// HandleSlimStreamStop stops the current transcoder and flushes downstream buffers.
func (p *AudioPipeline) HandleSlimStreamStop(reason string) {
	p.StopActive()
	epoch := p.hub.Flush()
	p.broadcastControl(ControlEvent{Type: "flush", Epoch: epoch, Volume: p.volume})
}

// HandlePause updates pause state and notifies control listeners.
func (p *AudioPipeline) HandlePause(paused bool) {
	p.mu.Lock()
	p.paused = paused
	p.mu.Unlock()
	st := p.CurrentState()
	st.Type = "pause"
	p.broadcastControl(st)
}

// HandleVolume updates volume state and notifies control listeners.
func (p *AudioPipeline) HandleVolume(vu slimproto.VolumeUpdate) {
	avg := (vu.LeftGain + vu.RightGain) / 2.0
	if avg < 0 {
		avg = 0
	}
	if avg > 1 {
		avg = 1
	}
	p.mu.Lock()
	p.volume = avg
	p.mu.Unlock()
	st := p.CurrentState()
	st.Type = "volume"
	p.broadcastControl(st)
}

// RequestFlush bumps the stream epoch, drops buffered frames, and broadcasts a flush event.
func (p *AudioPipeline) RequestFlush() uint32 {
	epoch := p.hub.Flush()
	st := p.CurrentState()
	st.Type = "flush"
	st.Epoch = epoch
	p.broadcastControl(st)
	return epoch
}

// RunPipeStream synchronously fans out raw audio bytes to active codec transcoders.
func (p *AudioPipeline) RunPipeStream(ctx context.Context, src io.ReadCloser, inArgs []string, rate, ch, bits int) {
	pipeCtx, cancel := context.WithCancel(ctx)
	p.mu.Lock()
	p.cancelPipe = cancel
	p.pipeRunning = true
	p.mu.Unlock()

	defer func() {
		cancel()
		p.mu.Lock()
		p.cancelPipe = nil
		p.pipeRunning = false
		p.pipeTargets = nil
		p.mu.Unlock()
	}()

	p.fanOutAndTranscode(pipeCtx, src, inArgs, rate, ch, bits)
}

// EnsurePipeCodec restarts an active continuous pipe source if a subscriber asks for an inactive codec.
func (p *AudioPipeline) EnsurePipeCodec(codec string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.pipeRunning || p.cancelPipe == nil {
		return
	}
	if p.pipeTargets != nil && p.pipeTargets[codec] {
		return
	}
	p.cancelPipe()
}

// StopActive cancels any running transcode workers.
func (p *AudioPipeline) StopActive() {
	p.mu.Lock()
	c := p.cancelRun
	cp := p.cancelPipe
	p.cancelRun = nil
	p.cancelPipe = nil
	p.mu.Unlock()
	if c != nil {
		c()
	}
	if cp != nil {
		cp()
	}
}

// fanOutAndTranscode determines which codecs have subscribers (or DefaultCodec) and feeds them via pipes.
func (p *AudioPipeline) fanOutAndTranscode(ctx context.Context, src io.ReadCloser, inArgs []string, rate, ch, bits int) {
	defer src.Close()

	targets := make([]string, 0, 3)
	for _, c := range []string{"opus", "flac", "pcm"} {
		if p.hub.HasSubscribers(c) {
			targets = append(targets, c)
		}
	}
	if len(targets) == 0 {
		targets = append(targets, p.cfg.DefaultCodec)
	}

	targetSet := make(map[string]bool, len(targets))
	for _, t := range targets {
		targetSet[t] = true
	}
	p.mu.Lock()
	p.pipeTargets = targetSet
	p.mu.Unlock()

	var (
		writers = make([]io.Writer, 0, len(targets))
		pClosers = make([]*io.PipeWriter, 0, len(targets))
		wg      sync.WaitGroup
	)
	for _, tc := range targets {
		pr, pw := io.Pipe()
		writers = append(writers, pw)
		pClosers = append(pClosers, pw)
		codecName := tc
		wg.Add(1)
		go func() {
			defer wg.Done()
			defer pr.Close()
			err := audio.RunTranscode(ctx, pr, audio.TranscodeOptions{
				FFmpegBin:   p.cfg.FFmpegBin,
				InputArgs:   inArgs,
				TargetCodec: codecName,
				OpusBitrate: p.cfg.OpusBitrate,
				SampleRate:  rate,
				Channels:    ch,
				Bits:        bits,
			}, p.hub)
			if err != nil && ctx.Err() == nil {
				log.Printf("[audio] transcoder %s stopped: %v", codecName, err)
			}
		}()
	}

	copyDone := make(chan struct{})
	defer close(copyDone)
	go func() {
		select {
		case <-ctx.Done():
			_ = src.Close()
		case <-copyDone:
		}
	}()

	mw := io.MultiWriter(writers...)
	_, _ = io.Copy(mw, src)
	for _, pw := range pClosers {
		_ = pw.Close()
	}
	wg.Wait()
}

// MarshalJSON helper for ControlEvent logging.
func (e ControlEvent) JSON() []byte {
	b, _ := json.Marshal(e)
	return b
}
