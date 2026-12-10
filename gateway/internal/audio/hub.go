package audio

import (
	"sync"
	"sync/atomic"
)

// Subscriber receives ROHA frames for a requested codec ("opus", "flac", or "pcm").
type Subscriber struct {
	ID    uint64
	Codec string
	Ch    chan Frame
}

// Hub fans out transcoded audio frames to connected HarmonyOS clients,
// tracks stream_epoch changes, and replays latest codec CSD headers on attach.
type Hub struct {
	mu      sync.RWMutex
	subs    map[uint64]*Subscriber
	csd     map[string]Frame // last CSD/header per codec
	lastFmt map[string]Frame // metadata template per codec

	epoch   atomic.Uint32
	seq     atomic.Uint32
	nextSub atomic.Uint64
	bytesTx atomic.Uint64
}

// NewHub constructs an audio broadcast Hub starting at epoch 1.
func NewHub() *Hub {
	h := &Hub{
		subs:    make(map[uint64]*Subscriber),
		csd:     make(map[string]Frame),
		lastFmt: make(map[string]Frame),
	}
	h.epoch.Store(1)
	return h
}

// CurrentEpoch returns the active monotonic stream epoch.
func (h *Hub) CurrentEpoch() uint32 {
	return h.epoch.Load()
}

// Stats returns hub telemetry.
type Stats struct {
	Epoch       uint32 `json:"epoch"`
	Subscribers int    `json:"subscribers"`
	BytesSent   uint64 `json:"bytes_sent"`
}

func (h *Hub) Stats() Stats {
	h.mu.RLock()
	n := len(h.subs)
	h.mu.RUnlock()
	return Stats{
		Epoch:       h.epoch.Load(),
		Subscribers: n,
		BytesSent:   h.bytesTx.Load(),
	}
}

// Subscribe registers a client channel for the requested codec and replays any active CSD frame.
func (h *Hub) Subscribe(codec string, bufLen int) (*Subscriber, func()) {
	if bufLen <= 0 {
		bufLen = 128
	}
	id := h.nextSub.Add(1)
	sub := &Subscriber{
		ID:    id,
		Codec: codec,
		Ch:    make(chan Frame, bufLen),
	}

	h.mu.Lock()
	h.subs[id] = sub
	if csdFrame, ok := h.csd[codec]; ok {
		csdFrame.StreamEpoch = h.epoch.Load()
		select {
		case sub.Ch <- csdFrame:
		default:
		}
	}
	h.mu.Unlock()

	cancel := func() {
		h.mu.Lock()
		if s, ok := h.subs[id]; ok {
			delete(h.subs, id)
			close(s.Ch)
		}
		h.mu.Unlock()
	}
	return sub, cancel
}

// Flush advances the stream epoch, clears cached CSDs, and broadcasts CodecControlFlush to all subscribers.
func (h *Hub) Flush() uint32 {
	newEpoch := h.epoch.Add(1)
	flushFrame := Frame{
		Codec:       CodecControlFlush,
		StreamEpoch: newEpoch,
		Sequence:    h.seq.Add(1),
	}

	h.mu.Lock()
	h.csd = make(map[string]Frame)
	for _, sub := range h.subs {
		// Drain stale queued audio frames for low-latency track switch/seek.
	drain:
		for {
			select {
			case <-sub.Ch:
			default:
				break drain
			}
		}
		select {
		case sub.Ch <- flushFrame:
		default:
		}
	}
	h.mu.Unlock()
	return newEpoch
}

// Publish sends a frame for a given codec bucket ("opus", "flac", "pcm").
// If isCSD is true, the frame is cached for late-joining subscribers.
func (h *Hub) Publish(codec string, frame Frame, isCSD bool) {
	frame.StreamEpoch = h.epoch.Load()
	frame.Sequence = h.seq.Add(1)
	h.bytesTx.Add(uint64(HeaderSize + len(frame.Payload)))

	h.mu.Lock()
	if isCSD {
		h.csd[codec] = frame
	}
	h.lastFmt[codec] = frame
	for _, sub := range h.subs {
		if sub.Codec != codec {
			continue
		}
		select {
		case sub.Ch <- frame:
		default:
			// Drop oldest frame on slow consumer rather than blocking live audio pipeline.
			select {
			case <-sub.Ch:
			default:
			}
			select {
			case sub.Ch <- frame:
			default:
			}
		}
	}
	h.mu.Unlock()
}

// HasSubscribers reports whether any client is listening for the given codec.
func (h *Hub) HasSubscribers(codec string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, sub := range h.subs {
		if sub.Codec == codec {
			return true
		}
	}
	return false
}
