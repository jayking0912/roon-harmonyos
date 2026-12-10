package sood

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	MulticastAddr  = "239.255.90.90"
	Port           = 9003
	BrokerServiceID = "00720724-5143-4a9b-abac-0e50cba674bb"
)

// CoreInfo describes a Roon Core discovered via SOOD.
type CoreInfo struct {
	Host           string `json:"host"`
	UniqueID       string `json:"unique_id"`
	Name           string `json:"name"`
	DisplayVersion string `json:"display_version"`
	ServiceID      string `json:"service_id"`
	TCPPort        int    `json:"tcp_port"`
	HTTPPort       int    `json:"http_port"`
}

// Packet represents a decoded SOOD v2 packet ('Q' query or 'R' response).
type Packet struct {
	Type  byte
	Props map[string]string
}

// BuildQuery serializes a SOOD v2 packet.
func BuildPacket(msgType byte, props map[string]string) ([]byte, error) {
	if msgType != 'Q' && msgType != 'R' {
		return nil, fmt.Errorf("invalid SOOD message type %q", msgType)
	}
	buf := make([]byte, 0, 128)
	buf = append(buf, 'S', 'O', 'O', 'D', 2, msgType)

	keys := make([]string, 0, len(props))
	for k := range props {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	for _, k := range keys {
		if len(k) > 255 {
			return nil, fmt.Errorf("SOOD key too long: %d", len(k))
		}
		v := props[k]
		if len(v) > 65534 {
			return nil, fmt.Errorf("SOOD value too long: %d", len(v))
		}
		buf = append(buf, byte(len(k)))
		buf = append(buf, k...)
		var vlen [2]byte
		binary.BigEndian.PutUint16(vlen[:], uint16(len(v)))
		buf = append(buf, vlen[:]...)
		buf = append(buf, v...)
	}
	return buf, nil
}

// ParsePacket decodes a SOOD v2 UDP payload.
func ParsePacket(data []byte) (Packet, error) {
	if len(data) < 6 {
		return Packet{}, errors.New("SOOD packet too short")
	}
	if string(data[:5]) != "SOOD\x02" {
		return Packet{}, errors.New("invalid SOOD magic/version")
	}
	pkt := Packet{
		Type:  data[5],
		Props: make(map[string]string),
	}
	if pkt.Type != 'Q' && pkt.Type != 'R' {
		return Packet{}, fmt.Errorf("unknown SOOD message type %q", pkt.Type)
	}
	pos := 6
	for pos < len(data) {
		klen := int(data[pos])
		pos++
		if pos+klen+2 > len(data) {
			return Packet{}, errors.New("truncated SOOD key")
		}
		key := string(data[pos : pos+klen])
		pos += klen
		vlen := binary.BigEndian.Uint16(data[pos : pos+2])
		pos += 2
		if vlen == 0xffff {
			pkt.Props[key] = ""
			continue
		}
		if pos+int(vlen) > len(data) {
			return Packet{}, errors.New("truncated SOOD value")
		}
		pkt.Props[key] = string(data[pos : pos+int(vlen)])
		pos += int(vlen)
	}
	return pkt, nil
}

// DiscoverCores broadcasts/multicasts SOOD broker queries on LAN (and optional unicast targets)
// until ctx expires or timeout elapses, returning deduplicated CoreInfo results.
func DiscoverCores(ctx context.Context, timeout time.Duration, unicastHosts ...string) ([]CoreInfo, error) {
	if timeout <= 0 {
		timeout = 2 * time.Second
	}
	tid := randomUUID()
	queryBytes, err := BuildPacket('Q', map[string]string{
		"query_service_id": BrokerServiceID,
		"_tid":             tid,
	})
	if err != nil {
		return nil, err
	}

	pc, err := net.ListenPacket("udp4", ":0")
	if err != nil {
		return nil, fmt.Errorf("listen udp4: %w", err)
	}
	defer pc.Close()

	targets := collectTargets(unicastHosts)
	for _, dst := range targets {
		addr, rErr := net.ResolveUDPAddr("udp4", dst)
		if rErr != nil {
			continue
		}
		_, _ = pc.WriteTo(queryBytes, addr)
	}

	deadline := time.Now().Add(timeout)
	if ctxDeadline, ok := ctx.Deadline(); ok && ctxDeadline.Before(deadline) {
		deadline = ctxDeadline
	}
	_ = pc.SetReadDeadline(deadline)

	seen := make(map[string]CoreInfo)
	buf := make([]byte, 4096)
	for {
		select {
		case <-ctx.Done():
			return mapValues(seen), nil
		default:
		}
		n, src, rErr := pc.ReadFrom(buf)
		if rErr != nil {
			var ne net.Error
			if errors.As(rErr, &ne) && ne.Timeout() {
				break
			}
			break
		}
		pkt, pErr := ParsePacket(buf[:n])
		if pErr != nil || pkt.Type != 'R' {
			continue
		}
		if pkt.Props["service_id"] != BrokerServiceID {
			continue
		}
		host := ""
		if udpAddr, ok := src.(*net.UDPAddr); ok {
			host = udpAddr.IP.String()
		}
		tcpPort, _ := strconv.Atoi(pkt.Props["tcp_port"])
		httpPort, _ := strconv.Atoi(pkt.Props["http_port"])
		if httpPort <= 0 {
			httpPort = 9100
		}
		uid := pkt.Props["unique_id"]
		if uid == "" {
			uid = host
		}
		seen[uid] = CoreInfo{
			Host:           host,
			UniqueID:       uid,
			Name:           pkt.Props["name"],
			DisplayVersion: pkt.Props["display_version"],
			ServiceID:      pkt.Props["service_id"],
			TCPPort:        tcpPort,
			HTTPPort:       httpPort,
		}
	}
	return mapValues(seen), nil
}

func collectTargets(unicastHosts []string) []string {
	set := map[string]struct{}{
		net.JoinHostPort(MulticastAddr, strconv.Itoa(Port)):     {},
		net.JoinHostPort("255.255.255.255", strconv.Itoa(Port)): {},
	}
	ifaces, err := net.Interfaces()
	if err == nil {
		for _, iface := range ifaces {
			if (iface.Flags&net.FlagUp) == 0 || (iface.Flags&net.FlagLoopback) != 0 {
				continue
			}
			addrs, aErr := iface.Addrs()
			if aErr != nil {
				continue
			}
			for _, a := range addrs {
				ipNet, ok := a.(*net.IPNet)
				if !ok {
					continue
				}
				ip4 := ipNet.IP.To4()
				if ip4 == nil || len(ipNet.Mask) != 4 {
					continue
				}
				bcast := make(net.IP, 4)
				for i := 0; i < 4; i++ {
					bcast[i] = ip4[i] | ^ipNet.Mask[i]
				}
				set[net.JoinHostPort(bcast.String(), strconv.Itoa(Port))] = struct{}{}
			}
		}
	}
	for _, h := range unicastHosts {
		h = strings.TrimSpace(h)
		if h == "" {
			continue
		}
		if _, _, err := net.SplitHostPort(h); err != nil {
			h = net.JoinHostPort(h, strconv.Itoa(Port))
		}
		set[h] = struct{}{}
	}
	out := make([]string, 0, len(set))
	for k := range set {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func mapValues(m map[string]CoreInfo) []CoreInfo {
	out := make([]CoreInfo, 0, len(m))
	for _, v := range m {
		out = append(out, v)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].UniqueID < out[j].UniqueID })
	return out
}

func randomUUID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%08x-%04x-%04x-%04x-%012x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}
