package moo

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestMessageParseAndMarshal(t *testing.T) {
	msg := Message{
		Verb:    VerbRequest,
		Name:    "com.roonlabs.transport:2/control",
		Headers: map[string]string{"Request-Id": "7"},
		Body:    []byte(`{"zone_or_output_id":"z1","control":"play"}`),
	}
	raw, err := msg.Marshal()
	if err != nil {
		t.Fatalf("Marshal error: %v", err)
	}
	parsed, err := ParseMessage(raw)
	if err != nil {
		t.Fatalf("ParseMessage error: %v", err)
	}
	if parsed.Verb != VerbRequest || parsed.Name != msg.Name {
		t.Fatalf("mismatch: %+v", parsed)
	}
	if parsed.Headers["Request-Id"] != "7" || string(parsed.Body) != string(msg.Body) {
		t.Fatalf("headers/body mismatch: %+v %q", parsed.Headers, string(parsed.Body))
	}
}

func TestParseCRLFAndErrors(t *testing.T) {
	crlf := []byte("MOO/1 COMPLETE Success\r\nRequest-Id: 1\r\nContent-Length: 2\r\n\r\n{}")
	m, err := ParseMessage(crlf)
	if err != nil || string(m.Body) != "{}" {
		t.Fatalf("CRLF parse failed: err=%v body=%q", err, string(m.Body))
	}

	bad := [][]byte{
		[]byte("MOO/1 REQUEST foo\n"),
		[]byte("HTTP/1.1 200 OK\n\n"),
		[]byte("MOO/1 BOGUS foo\n\n"),
		[]byte("MOO/1 REQUEST foo\nbadheader\n\n"),
		[]byte("MOO/1 REQUEST foo\nContent-Length: 10\n\nabc"),
	}
	for i, b := range bad {
		if _, err := ParseMessage(b); err == nil {
			t.Fatalf("case %d: expected error", i)
		}
	}
}

func TestProbeInfoAndClientRequest(t *testing.T) {
	upgrader := websocket.Upgrader{CheckOrigin: func(r *http.Request) bool { return true }}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api" {
			http.NotFound(w, r)
			return
		}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer conn.Close()
		for {
			_, raw, err := conn.ReadMessage()
			if err != nil {
				return
			}
			m, err := ParseMessage(raw)
			if err != nil {
				return
			}
			body, _ := json.Marshal(CoreMeta{
				CoreID:         "core-abc",
				DisplayName:    "TestCore",
				DisplayVersion: "1.8",
			})
			resp, _ := Message{
				Verb:    VerbComplete,
				Name:    "Success",
				Headers: map[string]string{"Request-Id": m.Headers["Request-Id"]},
				Body:    body,
			}.Marshal()
			_ = conn.WriteMessage(websocket.BinaryMessage, resp)
		}
	}))
	defer srv.Close()

	hostPort := strings.TrimPrefix(srv.URL, "http://")
	parts := strings.Split(hostPort, ":")
	port, err := strconv.Atoi(parts[1])
	if err != nil {
		t.Fatal(err)
	}

	meta, err := ProbeInfo(context.Background(), parts[0], port)
	if err != nil {
		t.Fatalf("ProbeInfo error: %v", err)
	}
	if meta.CoreID != "core-abc" || meta.DisplayName != "TestCore" {
		t.Fatalf("unexpected meta: %+v", meta)
	}

	cli := NewClient("ws://"+hostPort+"/api", t.TempDir(), "ext-id", "Test", nil)
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if err := cli.Connect(ctx); err != nil {
		t.Fatalf("Connect error: %v", err)
	}
	defer cli.Close()

	resp, err := cli.Request(ctx, "com.roonlabs.registry:1/info", nil)
	if err != nil {
		t.Fatalf("Request error: %v", err)
	}
	if resp.Name != "Success" {
		t.Fatalf("unexpected resp: %+v", resp)
	}
	if err := cli.SaveToken("tok-xyz"); err != nil {
		t.Fatal(err)
	}
	if got := cli.LoadToken(); got != "tok-xyz" {
		t.Fatalf("LoadToken = %q", got)
	}

	// Verify Marshal validation and missing-token LoadToken
	if _, err := (Message{}).Marshal(); err == nil {
		t.Fatal("expected error for empty MOO message")
	}
	cliEmpty := NewClient("ws://127.0.0.1:1/api", t.TempDir(), "ext", "Test", nil)
	if cliEmpty.LoadToken() != "" {
		t.Fatal("expected empty token")
	}
	if _, err := cliEmpty.Request(ctx, "com.roonlabs.registry:1/info", nil); err == nil {
		t.Fatal("expected error requesting on disconnected client")
	}
}
