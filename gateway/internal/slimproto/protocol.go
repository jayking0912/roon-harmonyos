package slimproto

import (
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"strings"
)

// StreamCommand mirrors a decoded SlimProto 'strm' command header (24 bytes) plus optional HTTP request.
type StreamCommand struct {
	Command       byte
	Autostart     byte
	Format        byte   // 'p'=PCM, 'f'=FLAC, 'm'=MP3, 'o'=Ogg, 'a'=AAC, 'l'=ALAC
	PCMSampleSize byte   // '0'=8, '1'=16, '2'=24, '3'=32, '?'=header
	PCMSampleRate byte   // '0'..'9', ':', '?'
	PCMChannels   byte   // '1', '2', '?'
	PCMEndianness byte   // '0'=BE, '1'=LE, '?'
	Threshold     byte
	SPDIFEnable   byte
	TransPeriod   byte
	TransType     byte
	Flags         byte
	OutputThresh  byte
	Reserved      byte
	ReplayGain    uint32
	ServerPort    uint16
	ServerIP      net.IP
	HTTPRequest   string
}

// AudioFormat returns normalized format details derived from the 'strm' header.
func (s StreamCommand) AudioFormat() (codec string, sampleRate int, channels int, bits int) {
	switch s.Format {
	case 'f':
		codec = "flac"
	case 'm':
		codec = "mp3"
	case 'o':
		codec = "ogg"
	case 'a':
		codec = "aac"
	case 'l':
		codec = "alac"
	default:
		codec = "pcm"
	}

	switch s.PCMSampleRate {
	case '0':
		sampleRate = 11025
	case '1':
		sampleRate = 22050
	case '2':
		sampleRate = 32000
	case '3':
		sampleRate = 44100
	case '4':
		sampleRate = 48000
	case '5':
		sampleRate = 8000
	case '6':
		sampleRate = 12000
	case '7':
		sampleRate = 16000
	case '8':
		sampleRate = 24000
	case '9':
		sampleRate = 96000
	case ':':
		sampleRate = 192000
	default:
		sampleRate = 44100
	}

	switch s.PCMChannels {
	case '1':
		channels = 1
	default:
		channels = 2
	}

	switch s.PCMSampleSize {
	case '0':
		bits = 8
	case '2':
		bits = 24
	case '3':
		bits = 32
	default:
		bits = 16
	}
	return
}

// FFmpegInputArgs returns ffmpeg `-f ...` input format args matching the stream command.
func (s StreamCommand) FFmpegInputArgs() []string {
	codec, rate, ch, bits := s.AudioFormat()
	if codec != "pcm" {
		return []string{"-f", codec}
	}
	fmtName := "s16le"
	switch bits {
	case 8:
		fmtName = "u8"
	case 24:
		if s.PCMEndianness == '0' {
			fmtName = "s24be"
		} else {
			fmtName = "s24le"
		}
	case 32:
		if s.PCMEndianness == '0' {
			fmtName = "s32be"
		} else {
			fmtName = "s32le"
		}
	default:
		if s.PCMEndianness == '0' {
			fmtName = "s16be"
		}
	}
	return []string{
		"-f", fmtName,
		"-ar", fmt.Sprintf("%d", rate),
		"-ac", fmt.Sprintf("%d", ch),
	}
}

// ParseStrm decodes a SlimProto 'strm' command payload.
func ParseStrm(body []byte) (StreamCommand, error) {
	if len(body) < 24 {
		return StreamCommand{}, fmt.Errorf("strm payload too short: %d", len(body))
	}
	ip := make(net.IP, 4)
	copy(ip, body[20:24])
	return StreamCommand{
		Command:       body[0],
		Autostart:     body[1],
		Format:        body[2],
		PCMSampleSize: body[3],
		PCMSampleRate: body[4],
		PCMChannels:   body[5],
		PCMEndianness: body[6],
		Threshold:     body[7],
		SPDIFEnable:   body[8],
		TransPeriod:   body[9],
		TransType:     body[10],
		Flags:         body[11],
		OutputThresh:  body[12],
		Reserved:      body[13],
		ReplayGain:    binary.BigEndian.Uint32(body[14:18]),
		ServerPort:    binary.BigEndian.Uint16(body[18:20]),
		ServerIP:      ip,
		HTTPRequest:   string(body[24:]),
	}, nil
}

// VolumeUpdate represents decoded gain values from an 'audg' command.
type VolumeUpdate struct {
	LeftGain       float64
	RightGain      float64
	DigitalVolume  bool
}

// ParseAudg decodes a SlimProto 'audg' payload (minimum 18 bytes).
func ParseAudg(body []byte) (VolumeUpdate, error) {
	if len(body) < 18 {
		return VolumeUpdate{}, fmt.Errorf("audg payload too short: %d", len(body))
	}
	newL := binary.BigEndian.Uint32(body[10:14])
	newR := binary.BigEndian.Uint32(body[14:18])
	return VolumeUpdate{
		LeftGain:      float64(newL) / 65536.0,
		RightGain:     float64(newR) / 65536.0,
		DigitalVolume: body[8] != 0,
	}, nil
}

// ParseMAC parses a colon/dash-separated MAC string into 6 bytes.
func ParseMAC(mac string) ([6]byte, error) {
	var out [6]byte
	clean := strings.ReplaceAll(strings.TrimSpace(mac), "-", ":")
	hw, err := net.ParseMAC(clean)
	if err != nil || len(hw) != 6 {
		return out, fmt.Errorf("invalid MAC %q", mac)
	}
	copy(out[:], hw)
	return out, nil
}

// BuildFrame wraps an uplink SlimProto command ('HELO', 'STAT', 'SETD', etc.).
func BuildFrame(tag string, payload []byte) ([]byte, error) {
	if len(tag) != 4 {
		return nil, errors.New("SlimProto tag must be 4 ASCII bytes")
	}
	buf := make([]byte, 8+len(payload))
	copy(buf[0:4], tag)
	binary.BigEndian.PutUint32(buf[4:8], uint32(len(payload)))
	copy(buf[8:], payload)
	return buf, nil
}

// BuildHelo builds a SlimProto HELO frame announcing Squeezelite-compatible capabilities.
func BuildHelo(mac [6]byte, modelName string) ([]byte, error) {
	if modelName == "" {
		modelName = "RoonOHOSGateway"
	}
	caps := fmt.Sprintf(
		"Model=squeezelite,AccuratePlayPoints=1,HasDigitalOut=1,HasPreAmp=1,ModelName=%s,MaxSampleRate=192000,pcm,flc",
		modelName,
	)
	payload := make([]byte, 36+len(caps))
	payload[0] = 12 // squeezelite device ID
	payload[1] = 0  // revision
	copy(payload[2:8], mac[:])
	// [8:24] zero UUID, [24:26] wlan_chlist=0, [26:34] bytes_received=0
	copy(payload[34:36], "en")
	copy(payload[36:], caps)
	return BuildFrame("HELO", payload)
}

// BuildSetdName builds a SETD frame reporting the player's display name (id=0).
func BuildSetdName(name string) ([]byte, error) {
	payload := make([]byte, 1+len(name)+1)
	payload[0] = 0
	copy(payload[1:], name)
	payload[len(payload)-1] = 0
	return BuildFrame("SETD", payload)
}

// BuildStat builds a 53-byte SlimProto STAT packet.
func BuildStat(event string, bytesReceived uint64, jiffies uint32, elapsedSec uint32, elapsedMs uint32, serverTimestamp uint32) ([]byte, error) {
	if len(event) != 4 {
		return nil, errors.New("STAT event must be 4 bytes")
	}
	p := make([]byte, 53)
	copy(p[0:4], event)
	// bytes_received at offset 15..23
	binary.BigEndian.PutUint64(p[15:23], bytesReceived)
	// jiffies at 25..29
	binary.BigEndian.PutUint32(p[25:29], jiffies)
	// buffer sizes at 29..37 (advertise 2MB buffer so server streams smoothly)
	binary.BigEndian.PutUint32(p[29:33], 2*1024*1024)
	binary.BigEndian.PutUint32(p[33:37], 512*1024)
	// elapsed seconds at 37..41
	binary.BigEndian.PutUint32(p[37:41], elapsedSec)
	// elapsed ms at 43..47
	binary.BigEndian.PutUint32(p[43:47], elapsedMs)
	// server timestamp at 47..51
	binary.BigEndian.PutUint32(p[47:51], serverTimestamp)
	return BuildFrame("STAT", p)
}
