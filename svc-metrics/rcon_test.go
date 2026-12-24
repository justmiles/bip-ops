package main

import (
	"bytes"
	"encoding/binary"
	"net"
	"regexp"
	"testing"
)

// fakeRCON serves one connection: answers auth with authID and the command
// with reply. It records the password it saw.
func fakeRCON(t *testing.T, authID int32, reply string) (port int, gotPassword chan string) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	gotPassword = make(chan string, 1)
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		_, pw, err := rconRecv(conn)
		if err != nil {
			return
		}
		gotPassword <- pw
		writePacket(conn, authID, 2, "")
		if authID == -1 {
			return
		}
		id, _, err := rconRecv(conn)
		if err != nil {
			return
		}
		writePacket(conn, int32(id), 0, reply)
	}()
	return ln.Addr().(*net.TCPAddr).Port, gotPassword
}

func writePacket(conn net.Conn, id, typ int32, body string) {
	var b bytes.Buffer
	p := body + "\x00\x00"
	_ = binary.Write(&b, binary.LittleEndian, int32(8+len(p)))
	_ = binary.Write(&b, binary.LittleEndian, id)
	_ = binary.Write(&b, binary.LittleEndian, typ)
	b.WriteString(p)
	_, _ = conn.Write(b.Bytes())
}

// Frozen Flame: login is "admin:<password>", reply is "N players online".
func TestRCONFrozenFlameCountRegex(t *testing.T) {
	port, gotPW := fakeRCON(t, 1, "2 players online\nAlice 123\nBob 456\n")
	t.Setenv("FF_RCON_PASSWORD", "secret")
	t.Setenv("FF_RCON_PORT", "")
	cfg := &MetricsConfig{Strategy: "rcon", RCON: &RCONConfig{
		Command:        "Admin_GetOnlinePlayers",
		PortEnv:        "FF_RCON_PORT",
		PasswordEnv:    "FF_RCON_PASSWORD",
		PasswordPrefix: "admin:",
		CountRegex:     `(\d+) players? online`,
	}}
	st, err := newStrategy(cfg)
	if err != nil {
		t.Fatal(err)
	}
	st.(*rconStrategy).port = port
	s, err := st.Collect()
	if err != nil {
		t.Fatal(err)
	}
	if pw := <-gotPW; pw != "admin:secret" {
		t.Errorf("password = %q, want admin:secret", pw)
	}
	if s.ActivePlayerCount != 2 || !s.ServerReady {
		t.Errorf("sample = %+v, want 2 players, ready", s)
	}
}

func TestRCONAuthRejected(t *testing.T) {
	port, _ := fakeRCON(t, -1, "")
	if _, err := rconExec(port, "wrong", "Admin_GetOnlinePlayers"); err == nil {
		t.Fatal("want error on auth id -1")
	}
}

func TestRCONCountRegexNoMatch(t *testing.T) {
	s := &rconStrategy{countRegex: regexp.MustCompile(`(\d+) players? online`)}
	if n, _ := s.parseResponse("garbage"); n != 0 {
		t.Errorf("count = %d, want 0", n)
	}
	if n, _ := s.parseResponse("0 players online\n"); n != 0 {
		t.Errorf("count = %d, want 0", n)
	}
}

func TestRCONDefaultPort(t *testing.T) {
	if p := (&RCONConfig{}).defaultPort(); p != 25575 {
		t.Errorf("default = %d, want 25575", p)
	}
	t.Setenv("FF_RCON_PORT", "")
	st, err := newStrategy(&MetricsConfig{Strategy: "rcon", RCON: &RCONConfig{PortEnv: "FF_RCON_PORT", Port: 27015}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*rconStrategy).port; p != 27015 {
		t.Errorf("port = %d, want 27015 from rcon.port", p)
	}
}
