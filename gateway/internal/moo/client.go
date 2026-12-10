package moo

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gorilla/websocket"
)

// CoreMeta describes the Roon Core metadata returned by com.roonlabs.registry:1/info.
type CoreMeta struct {
	CoreID         string `json:"core_id"`
	DisplayName    string `json:"display_name"`
	DisplayVersion string `json:"display_version"`
}

// ProbeInfo opens a short-lived WebSocket connection to ws://<host>:<port>/api
// and queries com.roonlabs.registry:1/info without requiring extension pairing.
func ProbeInfo(ctx context.Context, host string, port int) (CoreMeta, error) {
	u := url.URL{Scheme: "ws", Host: fmt.Sprintf("%s:%d", host, port), Path: "/api"}
	dialer := websocket.Dialer{HandshakeTimeout: 3 * time.Second}
	conn, _, err := dialer.DialContext(ctx, u.String(), nil)
	if err != nil {
		return CoreMeta{}, fmt.Errorf("dial %s: %w", u.String(), err)
	}
	defer conn.Close()

	req, err := Message{
		Verb: VerbRequest,
		Name: "com.roonlabs.registry:1/info",
		Headers: map[string]string{
			"Request-Id": "0",
		},
	}.Marshal()
	if err != nil {
		return CoreMeta{}, err
	}
	_ = conn.SetWriteDeadline(time.Now().Add(3 * time.Second))
	if err := conn.WriteMessage(websocket.BinaryMessage, req); err != nil {
		return CoreMeta{}, fmt.Errorf("write info request: %w", err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(3 * time.Second))
	_, raw, err := conn.ReadMessage()
	if err != nil {
		return CoreMeta{}, fmt.Errorf("read info response: %w", err)
	}
	msg, err := ParseMessage(raw)
	if err != nil {
		return CoreMeta{}, err
	}
	if msg.Verb != VerbComplete || msg.Name != "Success" {
		return CoreMeta{}, fmt.Errorf("registry/info failed: %s %s", msg.Verb, msg.Name)
	}
	var meta CoreMeta
	if err := json.Unmarshal(msg.Body, &meta); err != nil {
		return CoreMeta{}, fmt.Errorf("decode CoreMeta: %w", err)
	}
	return meta, nil
}

// TransportClient maintains a lightweight MOO/1 session with Roon Core for
// gateway-side extension status & transport state tracking (independent of proxied client WS).
type Client struct {
	wsURL       string
	tokenPath   string
	extensionID string
	displayName string

	mu     sync.Mutex
	conn   *websocket.Conn
	writeM sync.Mutex
	nextID atomic.Int64

	pendingMu sync.Mutex
	pending   map[string]chan Message

	onEvent func(Message)
}

// NewClient creates a managed MOO/1 client targeting ws://<host>:<port>/api.
func NewClient(wsURL, dataDir, extensionID, displayName string, onEvent func(Message)) *Client {
	return &Client{
		wsURL:       wsURL,
		tokenPath:   filepath.Join(dataDir, "roon-extension-token.json"),
		extensionID: extensionID,
		displayName: displayName,
		pending:     make(map[string]chan Message),
		onEvent:     onEvent,
	}
}

// Connect establishes the WebSocket session and starts the reader loop.
func (c *Client) Connect(ctx context.Context) error {
	dialer := websocket.Dialer{HandshakeTimeout: 5 * time.Second}
	conn, _, err := dialer.DialContext(ctx, c.wsURL, nil)
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.conn = conn
	c.mu.Unlock()

	go c.readLoop(conn)
	return nil
}

func (c *Client) readLoop(conn *websocket.Conn) {
	defer func() {
		_ = conn.Close()
		c.pendingMu.Lock()
		for k, ch := range c.pending {
			close(ch)
			delete(c.pending, k)
		}
		c.pendingMu.Unlock()
	}()
	for {
		_, raw, err := conn.ReadMessage()
		if err != nil {
			return
		}
		msg, pErr := ParseMessage(raw)
		if pErr != nil {
			continue
		}
		if msg.Verb == VerbRequest {
			// Respond to com.roonlabs.ping:1/ping automatically.
			if msg.Name == "com.roonlabs.ping:1/ping" {
				if rid := msg.Headers["Request-Id"]; rid != "" {
					resp, _ := Message{
						Verb:    VerbComplete,
						Name:    "Success",
						Headers: map[string]string{"Request-Id": rid},
					}.Marshal()
					_ = c.writeRaw(resp)
				}
			}
			continue
		}
		rid := msg.Headers["Request-Id"]
		c.pendingMu.Lock()
		ch, ok := c.pending[rid]
		if ok && msg.Verb == VerbComplete {
			delete(c.pending, rid)
		}
		c.pendingMu.Unlock()
		if ok {
			select {
			case ch <- msg:
			default:
			}
			if msg.Verb == VerbComplete {
				close(ch)
			}
		} else if c.onEvent != nil {
			c.onEvent(msg)
		}
	}
}

func (c *Client) writeRaw(data []byte) error {
	c.mu.Lock()
	conn := c.conn
	c.mu.Unlock()
	if conn == nil {
		return errors.New("MOO/1 client not connected")
	}
	c.writeM.Lock()
	defer c.writeM.Unlock()
	_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return conn.WriteMessage(websocket.BinaryMessage, data)
}

// Request sends a single-shot MOO/1 REQUEST and awaits its COMPLETE response.
func (c *Client) Request(ctx context.Context, name string, payload any) (Message, error) {
	rid := strconv.FormatInt(c.nextID.Add(1), 10)
	var body []byte
	if payload != nil {
		var err error
		body, err = json.Marshal(payload)
		if err != nil {
			return Message{}, err
		}
	}
	raw, err := Message{
		Verb:    VerbRequest,
		Name:    name,
		Headers: map[string]string{"Request-Id": rid},
		Body:    body,
	}.Marshal()
	if err != nil {
		return Message{}, err
	}

	ch := make(chan Message, 8)
	c.pendingMu.Lock()
	c.pending[rid] = ch
	c.pendingMu.Unlock()

	if err := c.writeRaw(raw); err != nil {
		c.pendingMu.Lock()
		delete(c.pending, rid)
		c.pendingMu.Unlock()
		return Message{}, err
	}

	for {
		select {
		case <-ctx.Done():
			c.pendingMu.Lock()
			delete(c.pending, rid)
			c.pendingMu.Unlock()
			return Message{}, ctx.Err()
		case msg, ok := <-ch:
			if !ok {
				return Message{}, errors.New("MOO/1 connection closed")
			}
			if msg.Verb == VerbComplete {
				return msg, nil
			}
		}
	}
}

// LoadToken reads the saved Roon extension authorization token if present.
func (c *Client) LoadToken() string {
	b, err := os.ReadFile(c.tokenPath)
	if err != nil {
		return ""
	}
	var obj struct {
		Token string `json:"token"`
	}
	if json.Unmarshal(b, &obj) != nil {
		return ""
	}
	return obj.Token
}

// SaveToken persists the Roon extension authorization token to disk.
func (c *Client) SaveToken(token string) error {
	if token == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(c.tokenPath), 0o700); err != nil {
		return err
	}
	b, _ := json.Marshal(map[string]string{"token": token})
	return os.WriteFile(c.tokenPath, b, 0o600)
}

// Close closes the underlying WebSocket connection.
func (c *Client) Close() error {
	c.mu.Lock()
	conn := c.conn
	c.conn = nil
	c.mu.Unlock()
	if conn != nil {
		return conn.Close()
	}
	return nil
}
