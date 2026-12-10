package audio

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
)

// OggPacket represents a demuxed Opus packet from an Ogg stream.
type OggPacket struct {
	IsCSD bool // true when packet is OpusHead codec-specific data
	Data  []byte
}

// ReadOggOpusPackets parses an Ogg/Opus byte stream from r and invokes fn for each
// OpusHead (IsCSD=true) and audio packet, skipping OpusTags headers.
func ReadOggOpusPackets(r io.Reader, fn func(OggPacket) error) error {
	var pktBuf bytes.Buffer
	var hdr [27]byte

	for {
		if _, err := io.ReadFull(r, hdr[:]); err != nil {
			if errors.Is(err, io.EOF) {
				return nil
			}
			return err
		}
		if string(hdr[0:4]) != "OggS" {
			return errors.New("invalid OggS page capture pattern")
		}
		numSegs := int(hdr[26])
		lacing := make([]byte, numSegs)
		if numSegs > 0 {
			if _, err := io.ReadFull(r, lacing); err != nil {
				return err
			}
		}

		// Total page body bytes
		bodyLen := 0
		for _, seg := range lacing {
			bodyLen += int(seg)
		}
		body := make([]byte, bodyLen)
		if bodyLen > 0 {
			if _, err := io.ReadFull(r, body); err != nil {
				return err
			}
		}

		// Reassemble packets across segments (255-byte segments continue into next segment).
		pos := 0
		for _, seg := range lacing {
			slen := int(seg)
			if slen > 0 {
				pktBuf.Write(body[pos : pos+slen])
				pos += slen
			}
			if slen < 255 {
				pkt := make([]byte, pktBuf.Len())
				copy(pkt, pktBuf.Bytes())
				pktBuf.Reset()

				if len(pkt) >= 8 && string(pkt[:8]) == "OpusHead" {
					if err := fn(OggPacket{IsCSD: true, Data: pkt}); err != nil {
						return err
					}
				} else if len(pkt) >= 8 && string(pkt[:8]) == "OpusTags" {
					// Skip Vorbis/Opus comment metadata packet.
					continue
				} else if len(pkt) > 0 {
					if err := fn(OggPacket{IsCSD: false, Data: pkt}); err != nil {
						return err
					}
				}
			}
		}
	}
}

// ParseOpusHeadChannelsSampleRate extracts channels and input sample rate from an OpusHead packet.
func ParseOpusHeadChannelsSampleRate(csd []byte) (channels uint8, sampleRate uint32) {
	if len(csd) < 16 || string(csd[:8]) != "OpusHead" {
		return 2, 48000
	}
	channels = csd[9]
	if channels == 0 {
		channels = 2
	}
	// Opus always decodes at 48kHz, though OpusHead stores original input sample rate at [12:16].
	origRate := binary.LittleEndian.Uint32(csd[12:16])
	if origRate == 0 {
		origRate = 48000
	}
	return channels, 48000
}
