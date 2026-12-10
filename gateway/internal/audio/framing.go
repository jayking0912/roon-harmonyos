package audio

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

const (
	FrameMagic   = "ROHA"
	FrameVersion = 1
	HeaderSize   = 24
)

// Codec identifies the audio payload encoding inside a ROHA frame.
type Codec uint8

const (
	CodecPCMS16LE     Codec = 1
	CodecPCMS24LE     Codec = 2
	CodecPCMS32LE     Codec = 3
	CodecFLAC         Codec = 4
	CodecOpusPkt      Codec = 5
	CodecOpusCSD      Codec = 6
	CodecControlFlush Codec = 7
)

// String returns a human-readable codec name.
func (c Codec) String() string {
	switch c {
	case CodecPCMS16LE:
		return "pcm_s16le"
	case CodecPCMS24LE:
		return "pcm_s24le"
	case CodecPCMS32LE:
		return "pcm_s32le"
	case CodecFLAC:
		return "flac"
	case CodecOpusPkt:
		return "opus_pkt"
	case CodecOpusCSD:
		return "opus_csd"
	case CodecControlFlush:
		return "flush"
	default:
		return fmt.Sprintf("unknown(%d)", uint8(c))
	}
}

// Frame is a single framed packet emitted over /ohos/audio/stream.
type Frame struct {
	Codec         Codec
	Channels      uint8
	BitsPerSample uint8
	SampleRate    uint32
	StreamEpoch   uint32
	Sequence      uint32
	Payload       []byte
}

// Marshal serializes a Frame into a 24-byte big-endian ROHA header plus payload.
func (f Frame) Marshal() []byte {
	out := make([]byte, HeaderSize+len(f.Payload))
	copy(out[0:4], FrameMagic)
	out[4] = FrameVersion
	out[5] = byte(f.Codec)
	out[6] = f.Channels
	out[7] = f.BitsPerSample
	binary.BigEndian.PutUint32(out[8:12], f.SampleRate)
	binary.BigEndian.PutUint32(out[12:16], f.StreamEpoch)
	binary.BigEndian.PutUint32(out[16:20], f.Sequence)
	binary.BigEndian.PutUint32(out[20:24], uint32(len(f.Payload)))
	copy(out[24:], f.Payload)
	return out
}

// ReadFrame reads a single ROHA frame from r.
func ReadFrame(r io.Reader) (Frame, error) {
	var hdr [HeaderSize]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return Frame{}, err
	}
	if string(hdr[0:4]) != FrameMagic {
		return Frame{}, fmt.Errorf("bad ROHA magic: %q", string(hdr[0:4]))
	}
	if hdr[4] != FrameVersion {
		return Frame{}, fmt.Errorf("unsupported ROHA version: %d", hdr[4])
	}
	plen := binary.BigEndian.Uint32(hdr[20:24])
	if plen > 8*1024*1024 {
		return Frame{}, fmt.Errorf("ROHA payload too large: %d", plen)
	}
	payload := make([]byte, plen)
	if plen > 0 {
		if _, err := io.ReadFull(r, payload); err != nil {
			return Frame{}, err
		}
	}
	return Frame{
		Codec:         Codec(hdr[5]),
		Channels:      hdr[6],
		BitsPerSample: hdr[7],
		SampleRate:    binary.BigEndian.Uint32(hdr[8:12]),
		StreamEpoch:   binary.BigEndian.Uint32(hdr[12:16]),
		Sequence:      binary.BigEndian.Uint32(hdr[16:20]),
		Payload:       payload,
	}, nil
}

// ParseHeader validates and decodes a 24-byte header slice.
func ParseHeader(hdr []byte) (Frame, uint32, error) {
	if len(hdr) < HeaderSize {
		return Frame{}, 0, errors.New("header too short")
	}
	if string(hdr[0:4]) != FrameMagic || hdr[4] != FrameVersion {
		return Frame{}, 0, errors.New("invalid ROHA header")
	}
	plen := binary.BigEndian.Uint32(hdr[20:24])
	return Frame{
		Codec:         Codec(hdr[5]),
		Channels:      hdr[6],
		BitsPerSample: hdr[7],
		SampleRate:    binary.BigEndian.Uint32(hdr[8:12]),
		StreamEpoch:   binary.BigEndian.Uint32(hdr[12:16]),
		Sequence:      binary.BigEndian.Uint32(hdr[16:20]),
	}, plen, nil
}
