package sood

import (
	"context"
	"net"
	"testing"
	"time"
)

func TestBuildAndParsePacket(t *testing.T) {
	props := map[string]string{
		"query_service_id": BrokerServiceID,
		"_tid":             "1234-5678",
	}
	raw, err := BuildPacket('Q', props)
	if err != nil {
		t.Fatalf("BuildPacket failed: %v", err)
	}
	parsed, err := ParsePacket(raw)
	if err != nil {
		t.Fatalf("ParsePacket failed: %v", err)
	}
	if parsed.Type != 'Q' {
		t.Fatalf("Type = %q", parsed.Type)
	}
	if parsed.Props["query_service_id"] != BrokerServiceID || parsed.Props["_tid"] != "1234-5678" {
		t.Fatalf("unexpected props: %#v", parsed.Props)
	}
}

func TestParseInvalidPackets(t *testing.T) {
	cases := [][]byte{
		[]byte("BAD"),
		[]byte("SOOD\x01Q"),
		[]byte("SOOD\x02X"),
		[]byte("SOOD\x02Q\x05ab"),
		[]byte("SOOD\x02Q\x01a\x00\x05hi"),
	}
	for i, c := range cases {
		if _, err := ParsePacket(c); err == nil {
			t.Fatalf("case %d: expected error", i)
		}
	}
	if _, err := BuildPacket('Z', nil); err == nil {
		t.Fatal("expected error for invalid msgType")
	}
}

func TestDiscoverCoresWithMockResponder(t *testing.T) {
	srv, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()

	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 2048)
		n, addr, rErr := srv.ReadFrom(buf)
		if rErr != nil {
			return
		}
		q, pErr := ParsePacket(buf[:n])
		if pErr != nil || q.Type != 'Q' {
			return
		}
		resp, _ := BuildPacket('R', map[string]string{
			"service_id":      BrokerServiceID,
			"unique_id":       "mock-core-id",
			"name":            "MockRoonCore",
			"display_version": "1.8 (build 806)",
			"tcp_port":        "9150",
			"http_port":       "9100",
			"_tid":            q.Props["_tid"],
		})
		_, _ = srv.WriteTo(resp, addr)
	}()

	cores, err := DiscoverCores(context.Background(), 500*time.Millisecond, srv.LocalAddr().String())
	if err != nil {
		t.Fatalf("DiscoverCores failed: %v", err)
	}
	<-done

	found := false
	for _, c := range cores {
		if c.UniqueID == "mock-core-id" && c.Name == "MockRoonCore" && c.HTTPPort == 9100 && c.TCPPort == 9150 {
			found = true
		}
	}
	if !found {
		t.Fatalf("mock core not found in results: %#v", cores)
	}
}
