package main

import (
	"fmt"
	"net"
	"time"
)

// a2sQuery is the A2S_INFO request payload.
var a2sQuery = []byte{0xFF, 0xFF, 0xFF, 0xFF, 0x54, 'S', 'o', 'u', 'r', 'c', 'e', ' ', 'E', 'n', 'g', 'i', 'n', 'e', ' ', 'Q', 'u', 'e', 'r', 'y', 0x00}

type a2sStrategy struct {
	port        int
	host        string // "", "loopback" or "container" (see A2SConfig.Host)
	excludeBots bool   // report players minus bots (see A2SConfig.ExcludeBots)
	ready       *ReadyConfig
	serverReady bool
}

func newA2SStrategy(port int, ready *ReadyConfig) Strategy {
	return &a2sStrategy{port: port, ready: ready}
}

func (s *a2sStrategy) Name() string { return "a2s" }

func (s *a2sStrategy) Collect() (Sample, error) {
	host := "127.0.0.1"
	if s.host == "container" {
		ip, err := containerIPv4()
		if err != nil {
			return Sample{}, fmt.Errorf("a2s host: %w", err)
		}
		host = ip
	}
	addr := net.JoinHostPort(host, fmt.Sprint(s.port))
	conn, err := net.DialTimeout("udp", addr, 5*time.Second)
	if err != nil {
		return Sample{}, fmt.Errorf("a2s dial: %w", err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(5 * time.Second))

	buf := make([]byte, 1400)
	n, err := a2sExchange(conn, a2sQuery, buf)
	if err != nil {
		return Sample{}, err
	}
	// Servers that follow Valve's 2020 A2S change (Space Engineers) first answer
	// with S2C_CHALLENGE (0x41 + 4 bytes); repeat the query with the challenge.
	if n >= 9 && buf[4] == 0x41 {
		q := append(append([]byte{}, a2sQuery...), buf[5:9]...)
		if n, err = a2sExchange(conn, q, buf); err != nil {
			return Sample{}, err
		}
	}

	info, err := parseA2SInfo(buf[:n])
	if err != nil {
		return Sample{}, fmt.Errorf("a2s parse: %w", err)
	}
	count := info.players
	if s.excludeBots {
		count = info.humans()
	}

	s.serverReady = true
	return Sample{
		ActivePlayerCount: count,
		ServerReady:       s.serverReady,
	}, nil
}

// a2sExchange sends one A2S packet and reads one reply into buf.
func a2sExchange(conn net.Conn, query, buf []byte) (int, error) {
	if _, err := conn.Write(query); err != nil {
		return 0, fmt.Errorf("a2s send: %w", err)
	}
	n, err := conn.Read(buf)
	if err != nil {
		return 0, fmt.Errorf("a2s recv: %w", err)
	}
	return n, nil
}

// a2sInfo holds the counts of an A2S_INFO reply.
type a2sInfo struct {
	players int // clients in the game, bots included
	bots    int // bots among them (0 when the reply ends before the field)
}

// humans is the player count without bots, never below 0.
func (i a2sInfo) humans() int {
	if i.bots >= i.players {
		return 0
	}
	return i.players - i.bots
}

// parseA2SInfo extracts the player and bot counts from an A2S_INFO (0x49) response.
// Response layout (after 4-byte FF prefix):
//
//	[0x49] [protocol] [name\0] [map\0] [folder\0] [game\0] [2 bytes appid] [1 byte players] [1 byte max players] [1 byte bots] ...
func parseA2SInfo(data []byte) (a2sInfo, error) {
	if len(data) < 6 {
		return a2sInfo{}, fmt.Errorf("response too short (%d bytes)", len(data))
	}
	// Skip 4-byte prefix (0xFF x4) + 1 byte type + 1 byte protocol
	off := 6
	if data[4] != 0x49 {
		// A challenge (0x41) is answered in Collect before parsing.
		return a2sInfo{}, fmt.Errorf("unexpected response type 0x%02x (expected 0x49)", data[4])
	}
	// Skip 4 null-terminated strings: name, map, folder, game
	for i := 0; i < 4; i++ {
		idx := indexByte(data, off, 0x00)
		if idx < 0 {
			return a2sInfo{}, fmt.Errorf("malformed A2S_INFO response (missing string %d)", i)
		}
		off = idx + 1
	}
	// Skip 2-byte app ID
	off += 2
	if off >= len(data) {
		return a2sInfo{}, fmt.Errorf("response truncated before player count")
	}
	info := a2sInfo{players: int(data[off])}
	if off+2 < len(data) {
		info.bots = int(data[off+2])
	}
	return info, nil
}

func indexByte(data []byte, start int, b byte) int {
	for i := start; i < len(data); i++ {
		if data[i] == b {
			return i
		}
	}
	return -1
}

// containerIPv4 returns the first non-loopback IPv4 address of this host (the
// container's own address on its network).
func containerIPv4() (string, error) {
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return "", err
	}
	for _, a := range addrs {
		if ipn, ok := a.(*net.IPNet); ok && !ipn.IP.IsLoopback() {
			if ip4 := ipn.IP.To4(); ip4 != nil {
				return ip4.String(), nil
			}
		}
	}
	return "", fmt.Errorf("no non-loopback IPv4 address")
}
