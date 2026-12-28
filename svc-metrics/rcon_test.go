package main

import (
	"bytes"
	"encoding/binary"
	"net"
	"os"
	"regexp"
	"strconv"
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

// Squad: the RCON secret is generated per launch by start.sh and written to
// password_file, which is read on every poll and wins over password_env.
func TestRCONPasswordFile(t *testing.T) {
	reply := `{"MaxPlayers":40,"PlayerCount_I":"3","Password_b":true}`
	port, gotPW := fakeRCON(t, 1, reply)
	file := t.TempDir() + "/secret"
	if err := os.WriteFile(file, []byte("abc123\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SQ_RCON_PORT", strconv.Itoa(port))
	t.Setenv("SQ_RCON_PASSWORD", "fromenv")
	st, err := newStrategy(&MetricsConfig{Strategy: "rcon", RCON: &RCONConfig{
		Command:      "ShowServerInfo",
		CountRegex:   `"PlayerCount_I":"(\d+)"`,
		PortEnv:      "SQ_RCON_PORT",
		PasswordEnv:  "SQ_RCON_PASSWORD",
		PasswordFile: file,
	}})
	if err != nil {
		t.Fatal(err)
	}
	s, err := st.Collect()
	if err != nil {
		t.Fatal(err)
	}
	if pw := <-gotPW; pw != "abc123" {
		t.Errorf("password = %q, want the file contents", pw)
	}
	if s.ActivePlayerCount != 3 || !s.ServerReady {
		t.Errorf("sample = %+v, want 3 players and ready", s)
	}
}

func TestRCONPasswordFileMissingFallsBackToEnv(t *testing.T) {
	c := &RCONConfig{PasswordEnv: "SQ_RCON_PASSWORD", PasswordFile: t.TempDir() + "/none"}
	t.Setenv("SQ_RCON_PASSWORD", "fromenv")
	if got := c.loginPassword(); got != "fromenv" {
		t.Errorf("loginPassword = %q, want fromenv", got)
	}
}

// Squad follows the Valve spec: the login gets an empty RESPONSE_VALUE (id 1)
// before the AUTH_RESPONSE (id 1), so the command reply is the third packet.
func TestRCONExecSkipsSpecAuthPackets(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		if _, _, err := rconRecv(conn); err != nil {
			return
		}
		writePacket(conn, 1, 0, "")
		writePacket(conn, 1, 2, "")
		id, _, err := rconRecv(conn)
		if err != nil {
			return
		}
		writePacket(conn, int32(id), 0, `{"PlayerCount_I":"7"}`)
	}()
	body, err := rconExec(ln.Addr().(*net.TCPAddr).Port, "pw", "ShowServerInfo")
	if err != nil {
		t.Fatal(err)
	}
	if body != `{"PlayerCount_I":"7"}` {
		t.Errorf("body = %q", body)
	}
}

func TestRCONExecSpecAuthRejected(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		if _, _, err := rconRecv(conn); err != nil {
			return
		}
		writePacket(conn, 1, 0, "")
		writePacket(conn, -1, 2, "")
		_, _, _ = rconRecv(conn)
	}()
	if _, err := rconExec(ln.Addr().(*net.TCPAddr).Port, "bad", "ShowServerInfo"); err == nil {
		t.Fatal("want an auth error")
	}
}

// HumanitZ answers the login with two "None" packets (RESPONSE_VALUE, then
// AUTH_RESPONSE, both id 1) and the command with id 0 or 1 whatever id it was
// sent with. Before JUST-399 the second "None" was taken as the reply, so the
// player count always read 0 and the stop save reply was never seen.
func TestRCONExecSkipsHumanitZAuthPackets(t *testing.T) {
	for _, replyID := range []int32{0, 1} {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ln.Close() })
		go func() {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			defer conn.Close()
			if _, _, err := rconRecv(conn); err != nil {
				return
			}
			writePacket(conn, 1, 0, "None")
			writePacket(conn, 1, 2, "None")
			if _, _, err := rconRecv(conn); err != nil {
				return
			}
			writePacket(conn, replyID, 0, "Game saved!")
		}()
		body, err := rconExec(ln.Addr().(*net.TCPAddr).Port, "pw", "save")
		if err != nil {
			t.Fatal(err)
		}
		if body != "Game saved!" {
			t.Errorf("reply id %d: body = %q", replyID, body)
		}
	}
}
