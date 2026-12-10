package slimproto

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/textproto"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// StreamStartEvent is emitted when Roon Core starts a new audio stream ('strm s').
type StreamStartEvent struct {
	Command     StreamCommand
	Reader      io.ReadCloser // Body of HTTP audio stream (closed when stopped or replaced)
	FFmpegArgs  []string
	Codec       string
	SampleRate  int
	Channels    int
	Bits        int
}

// Callbacks receives lifecycle notifications from SlimProto Client.
type Callbacks struct {
	OnStreamStart func(StreamStartEvent)
	OnStreamStop  func(reason string)
	OnPause       func(paused bool)
	OnVolume      func(VolumeUpdate)
}

// Client implements the outbound SlimProto TCP control connection to Roon Core (:3483)
// and pulls HTTP audio streams whenever Core sends 'strm s'.
type Client struct {
	coreHost   string
	slimPort   int
	playerName string
	mac        [6]byte
	cb         Callbacks

	writeMu sync.Mutex
	conn    net.Conn

	streamMu   sync.Mutex
	streamConn net.Conn
	streamGen  atomic.Uint64

	bytesRx   atomic.Uint64
	startTime time.Time
	paused    atomic.Bool
}

// NewClient constructs a SlimProto receiver client.
func NewClient(coreHost string, slimPort int, playerName, macStr string, cb Callbacks) (*Client, error) {
	mac, err := ParseMAC(macStr)
	if err != nil {
		return nil, err
	}
	if slimPort <= 0 {
		slimPort = 3483
	}
	if playerName == "" {
		playerName = "HarmonyOS Gateway"
	}
	return &Client{
		coreHost:   coreHost,
		slimPort:   slimPort,
		playerName: playerName,
		mac:        mac,
		cb:         cb,
		startTime:  time.Now(),
	}, nil
}

// Run maintains the SlimProto session with exponential backoff until ctx is canceled.
func (c *Client) Run(ctx context.Context) error {
	backoff := 500 * time.Millisecond
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		err := c.runOnce(ctx)
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err != nil {
			log.Printf("[slimproto] disconnected: %v (retry in %v)", err, backoff)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(backoff):
		}
		if backoff < 10*time.Second {
			backoff *= 2
		}
	}
}

func (c *Client) runOnce(ctx context.Context) error {
	addr := net.JoinHostPort(c.coreHost, strconv.Itoa(c.slimPort))
	dialer := net.Dialer{Timeout: 5 * time.Second}
	conn, err := dialer.DialContext(ctx, "tcp", addr)
	if err != nil {
		return fmt.Errorf("dial %s: %w", addr, err)
	}
	defer func() {
		c.closeActiveStream("slimproto_closed")
		c.writeMu.Lock()
		c.conn = nil
		c.writeMu.Unlock()
		_ = conn.Close()
	}()

	c.writeMu.Lock()
	c.conn = conn
	c.writeMu.Unlock()

	go func() {
		<-ctx.Done()
		_ = conn.Close()
	}()

	helo, err := BuildHelo(c.mac, "RoonOHOSGateway")
	if err != nil {
		return err
	}
	if err := c.sendRaw(helo); err != nil {
		return err
	}
	setd, _ := BuildSetdName(c.playerName)
	if err := c.sendRaw(setd); err != nil {
		return err
	}

	// Periodic heartbeat loop.
	hbDone := make(chan struct{})
	defer close(hbDone)
	go c.heartbeatLoop(ctx, hbDone)

	var lenBuf [2]byte
	for {
		if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
			return err
		}
		frameLen := int(binary.BigEndian.Uint16(lenBuf[:]))
		if frameLen < 4 {
			return fmt.Errorf("invalid downlink frame length %d", frameLen)
		}
		frame := make([]byte, frameLen)
		if _, err := io.ReadFull(conn, frame); err != nil {
			return err
		}
		tag := string(frame[:4])
		body := frame[4:]
		if err := c.handleDownlink(ctx, tag, body); err != nil {
			return err
		}
	}
}

func (c *Client) heartbeatLoop(ctx context.Context, done <-chan struct{}) {
	ticker := time.NewTicker(1 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-done:
			return
		case <-ticker.C:
			_ = c.sendStat("STMt", 0)
		}
	}
}

func (c *Client) handleDownlink(ctx context.Context, tag string, body []byte) error {
	switch tag {
	case "setd":
		if len(body) >= 1 && body[0] == 0 {
			resp, _ := BuildSetdName(c.playerName)
			return c.sendRaw(resp)
		}
	case "strm":
		cmd, err := ParseStrm(body)
		if err != nil {
			return nil
		}
		switch cmd.Command {
		case 's':
			c.startStream(ctx, cmd)
		case 'q', 'f':
			c.paused.Store(false)
			c.closeActiveStream("stop")
			_ = c.sendStat("STMf", 0)
		case 'p':
			c.paused.Store(true)
			if c.cb.OnPause != nil {
				c.cb.OnPause(true)
			}
			_ = c.sendStat("STMp", 0)
		case 'u':
			c.paused.Store(false)
			if c.cb.OnPause != nil {
				c.cb.OnPause(false)
			}
			_ = c.sendStat("STMr", 0)
		case 't':
			ts := uint32(0)
			if cmd.ReplayGain != 0 {
				ts = cmd.ReplayGain
			}
			return c.sendStat("STMt", ts)
		}
	case "audg":
		if vu, err := ParseAudg(body); err == nil && c.cb.OnVolume != nil {
			c.cb.OnVolume(vu)
		}
	}
	return nil
}

func (c *Client) startStream(ctx context.Context, cmd StreamCommand) {
	c.closeActiveStream("replaced")
	gen := c.streamGen.Add(1)

	host := c.coreHost
	if cmd.ServerIP != nil && !cmd.ServerIP.Equal(net.IPv4zero) {
		host = cmd.ServerIP.String()
	}
	port := int(cmd.ServerPort)
	if port <= 0 {
		port = 9000
	}

	reqStr := cmd.HTTPRequest
	if strings.TrimSpace(reqStr) == "" {
		reqStr = fmt.Sprintf("GET /stream.mp3?player=%02x:%02x:%02x:%02x:%02x:%02x HTTP/1.0\r\n\r\n",
			c.mac[0], c.mac[1], c.mac[2], c.mac[3], c.mac[4], c.mac[5])
	}

	dialer := net.Dialer{Timeout: 5 * time.Second}
	sc, err := dialer.DialContext(ctx, "tcp", net.JoinHostPort(host, strconv.Itoa(port)))
	if err != nil {
		log.Printf("[slimproto] stream dial %s:%d failed: %v", host, port, err)
		_ = c.sendStat("STMn", 0)
		return
	}

	c.streamMu.Lock()
	c.streamConn = sc
	c.streamMu.Unlock()

	if _, err := io.WriteString(sc, reqStr); err != nil {
		_ = sc.Close()
		_ = c.sendStat("STMn", 0)
		return
	}

	br := bufio.NewReaderSize(sc, 64*1024)
	tp := textproto.NewReader(br)
	statusLine, err := tp.ReadLine()
	if err != nil || !strings.Contains(statusLine, "200") {
		log.Printf("[slimproto] stream HTTP bad status %q err=%v", statusLine, err)
		_ = sc.Close()
		_ = c.sendStat("STMn", 0)
		return
	}
	if _, err := tp.ReadMIMEHeader(); err != nil {
		_ = sc.Close()
		_ = c.sendStat("STMn", 0)
		return
	}

	_ = c.sendStat("STMc", 0)
	_ = c.sendStat("STMs", 0)
	c.paused.Store(false)

	codec, rate, ch, bits := cmd.AudioFormat()
	rc := &trackedReadCloser{
		r: br,
		closeFn: func() error {
			return sc.Close()
		},
		onBytes: func(n int) {
			c.bytesRx.Add(uint64(n))
		},
		onEOF: func() {
			if c.streamGen.Load() == gen {
				_ = c.sendStat("STMd", 0)
				_ = c.sendStat("STMu", 0)
			}
		},
	}

	if c.cb.OnStreamStart != nil {
		c.cb.OnStreamStart(StreamStartEvent{
			Command:    cmd,
			Reader:     rc,
			FFmpegArgs: cmd.FFmpegInputArgs(),
			Codec:      codec,
			SampleRate: rate,
			Channels:   ch,
			Bits:       bits,
		})
	} else {
		_ = rc.Close()
	}
}

func (c *Client) closeActiveStream(reason string) {
	c.streamMu.Lock()
	sc := c.streamConn
	c.streamConn = nil
	c.streamMu.Unlock()
	if sc != nil {
		_ = sc.Close()
		if c.cb.OnStreamStop != nil {
			c.cb.OnStreamStop(reason)
		}
	}
}

func (c *Client) sendStat(event string, serverTS uint32) error {
	jiffies := uint32(time.Since(c.startTime).Milliseconds())
	pkt, err := BuildStat(event, c.bytesRx.Load(), jiffies, jiffies/1000, jiffies, serverTS)
	if err != nil {
		return err
	}
	return c.sendRaw(pkt)
}

func (c *Client) sendRaw(data []byte) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	if c.conn == nil {
		return errors.New("not connected")
	}
	_ = c.conn.SetWriteDeadline(time.Now().Add(3 * time.Second))
	_, err := c.conn.Write(data)
	return err
}

type trackedReadCloser struct {
	r       io.Reader
	closeFn func() error
	onBytes func(int)
	onEOF   func()
	once    sync.Once
}

func (t *trackedReadCloser) Read(p []byte) (int, error) {
	n, err := t.r.Read(p)
	if n > 0 && t.onBytes != nil {
		t.onBytes(n)
	}
	if errors.Is(err, io.EOF) && t.onEOF != nil {
		t.once.Do(t.onEOF)
	}
	return n, err
}

func (t *trackedReadCloser) Close() error {
	return t.closeFn()
}
