package main

import (
	"encoding/hex"
	"net"
	"testing"
)

// A2S_INFO reply captured from a Squad 44 dedicated server (app 746200, build
// 21989442) on its query port, 0 of 50 players.
const squad44A2SInfo = "ffffffff49114269704f7073204a5553542d333220746573740056656768656c204f6666656e736976652052616e646f6d20303100706f7374736372697074756d00706f7374736372697074756d000000003200646c000064657600b16b1e00a455ebcecf40014255494c4449443a302c4f574e494e4749443a39303330303438303136353838303833322c4f574e494e474e414d453a4269704f7073204a5553542d333220746573742c53455353494f4e464c4147533a3137312c4d6174636854696d656f75745f663a3132302e3030303030302c5075626c696351756575655f693a3000dc3b0b0000000000"

func TestParseA2SInfoSquad44(t *testing.T) {
	t.Parallel()
	data, err := hex.DecodeString(squad44A2SInfo)
	if err != nil {
		t.Fatal(err)
	}
	info, err := parseA2SInfo(data)
	if err != nil {
		t.Fatal(err)
	}
	if n := info.players; n != 0 {
		t.Errorf("players = %d, want 0", n)
	}
}

func TestA2SPortFallback(t *testing.T) {
	t.Setenv("SQ44_QUERY_PORT", "")
	st, err := newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{QueryPortEnv: "SQ44_QUERY_PORT", Port: 27165}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 27165 {
		t.Errorf("port = %d, want 27165 from a2s.port", p)
	}

	st, err = newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 27015 {
		t.Errorf("port = %d, want default 27015", p)
	}

	t.Setenv("SQ44_QUERY_PORT", "30000")
	st, err = newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{QueryPortEnv: "SQ44_QUERY_PORT", Port: 27165}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 30000 {
		t.Errorf("port = %d, want 30000 from env", p)
	}
}

func TestA2SHost(t *testing.T) {
	st, err := newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{Host: "container"}})
	if err != nil {
		t.Fatal(err)
	}
	if h := st.(*a2sStrategy).host; h != "container" {
		t.Errorf("host = %q, want container", h)
	}
	if _, err := newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{Host: "10.0.0.1"}}); err == nil {
		t.Error("want an error for an unknown a2s host")
	}
}

// The container probe answers from the host's own IPv4 when loopback is ignored.
func TestA2SContainerHostQueries(t *testing.T) {
	ip, err := containerIPv4()
	if err != nil {
		t.Skip("no non-loopback IPv4 here:", err)
	}
	conn, err := net.ListenPacket("udp4", ip+":0")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	reply, _ := hex.DecodeString(squad44A2SInfo)
	go func() {
		buf := make([]byte, 1400)
		_, from, err := conn.ReadFrom(buf)
		if err == nil {
			_, _ = conn.WriteTo(reply, from)
		}
	}()
	s := &a2sStrategy{port: conn.LocalAddr().(*net.UDPAddr).Port, host: "container"}
	sample, err := s.Collect()
	if err != nil {
		t.Fatal(err)
	}
	if !sample.ServerReady || sample.ActivePlayerCount != 0 {
		t.Errorf("sample = %+v, want ready with 0 players", sample)
	}
}

// A2S replies captured from a Space Engineers dedicated server (app 298740,
// build 1211019): first S2C_CHALLENGE, then A2S_INFO with 0 of 8 players.
const (
	spaceEngineersA2SChallenge = "ffffffff41fa761965"
	spaceEngineersA2SInfo      = "ffffffff49114269704f707320537061636520456e67696e6565727320536572766572005365636f6e6420576f726c6400537061636520456e67696e6565727300537061636520456e67696e65657273000000000800647700013132313130313900b1886900f821ceebcf400167726f75704964302076657273696f6e3132313130313920646174616861736864757667333231367a5a57492f6f78635544464f48496c734e45413d206d6f6473302067616d656d6f646543207669657733303030206d6f6473546f74616c53697a65300072bc030000000000"
)

// A server that answers with a challenge gets the query again with the
// challenge appended, and only then sends A2S_INFO.
func TestA2SChallenge(t *testing.T) {
	conn, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	challenge, _ := hex.DecodeString(spaceEngineersA2SChallenge)
	info, _ := hex.DecodeString(spaceEngineersA2SInfo)
	want := append(append([]byte{}, a2sQuery...), challenge[5:9]...)
	errc := make(chan string, 1)
	go func() {
		buf := make([]byte, 1400)
		n, from, err := conn.ReadFrom(buf)
		if err != nil || string(buf[:n]) != string(a2sQuery) {
			errc <- "first packet is not a plain A2S_INFO query"
			return
		}
		_, _ = conn.WriteTo(challenge, from)
		n, from, err = conn.ReadFrom(buf)
		if err != nil || string(buf[:n]) != string(want) {
			errc <- "second packet does not carry the challenge"
			return
		}
		_, _ = conn.WriteTo(info, from)
		errc <- ""
	}()
	s := &a2sStrategy{port: conn.LocalAddr().(*net.UDPAddr).Port}
	sample, err := s.Collect()
	if msg := <-errc; msg != "" {
		t.Fatal(msg)
	}
	if err != nil {
		t.Fatal(err)
	}
	if !sample.ServerReady || sample.ActivePlayerCount != 0 {
		t.Errorf("sample = %+v, want ready with 0 players", sample)
	}
	if got, err := parseA2SInfo(info); err != nil || got.players != 0 {
		t.Errorf("parseA2SInfo = %+v, %v; want 0 players", got, err)
	}
}

// A2S_INFO reply captured from a Counter-Strike: Condition Zero server (HLDS app 90,
// mod czero, build 10211) with 4 bots and no players: players 4, max 16, bots 4.
const czeroA2SInfo = "ffffffff493062656e64657236392072756e330064655f64757374325f637a00637a65726f00436f6e646974696f6e205a65726f005000041004646c0101312e302e302e332f537464696f00b1876900d4836beecf4001005000000000000000"

func TestParseA2SInfoBots(t *testing.T) {
	t.Parallel()
	data, err := hex.DecodeString(czeroA2SInfo)
	if err != nil {
		t.Fatal(err)
	}
	info, err := parseA2SInfo(data)
	if err != nil {
		t.Fatal(err)
	}
	if info.players != 4 || info.bots != 4 || info.humans() != 0 {
		t.Errorf("info = %+v humans %d, want 4 players, 4 bots, 0 humans", info, info.humans())
	}
	if h := (a2sInfo{players: 5, bots: 3}).humans(); h != 2 {
		t.Errorf("humans = %d, want 2", h)
	}
	if h := (a2sInfo{players: 1, bots: 3}).humans(); h != 0 {
		t.Errorf("humans = %d, want 0 (never negative)", h)
	}
}

func TestA2SExcludeBotsConfig(t *testing.T) {
	st, err := newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{ExcludeBots: true}})
	if err != nil {
		t.Fatal(err)
	}
	if !st.(*a2sStrategy).excludeBots {
		t.Error("excludeBots = false, want true from a2s.exclude_bots")
	}
}

// serveA2S answers every A2S_INFO sent to addr with the squad44 reply until
// the test ends, and returns the bound port.
func serveA2S(t *testing.T, addr string) int {
	t.Helper()
	conn, err := net.ListenPacket("udp4", addr)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	reply, _ := hex.DecodeString(squad44A2SInfo)
	go func() {
		buf := make([]byte, 1400)
		for {
			_, from, err := conn.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = conn.WriteTo(reply, from)
		}
	}()
	return conn.LocalAddr().(*net.UDPAddr).Port
}

// With no host set, a server bound only to the container address (srcds) is
// found after 127.0.0.1 fails, and later polls ask the container address first.
func TestA2SDefaultHostFallsBackToContainer(t *testing.T) {
	ip, err := containerIPv4()
	if err != nil {
		t.Skip("no non-loopback IPv4 here:", err)
	}
	s := &a2sStrategy{port: serveA2S(t, ip+":0")}
	for i := 0; i < 2; i++ {
		sample, err := s.Collect()
		if err != nil {
			t.Fatalf("poll %d: %v", i, err)
		}
		if !sample.ServerReady || sample.ActivePlayerCount != 0 {
			t.Errorf("poll %d: sample = %+v, want ready with 0 players", i, sample)
		}
		if s.answered != "container" {
			t.Errorf("poll %d: answered = %q, want container", i, s.answered)
		}
	}
	if o := s.hostOrder(); o[0] != "container" {
		t.Errorf("host order = %v, want container first", o)
	}
}

// With no host set, a server bound only to 127.0.0.1 still answers.
func TestA2SDefaultHostLoopback(t *testing.T) {
	s := &a2sStrategy{port: serveA2S(t, "127.0.0.1:0")}
	sample, err := s.Collect()
	if err != nil {
		t.Fatal(err)
	}
	if !sample.ServerReady || s.answered != "loopback" {
		t.Errorf("sample = %+v answered = %q, want ready via loopback", sample, s.answered)
	}
}

// An explicit host is the only address tried.
func TestA2SExplicitHostOnly(t *testing.T) {
	for _, h := range []string{"loopback", "container"} {
		s := &a2sStrategy{host: h}
		if o := s.hostOrder(); len(o) != 1 || o[0] != h {
			t.Errorf("host %s: order = %v, want only %s", h, o, h)
		}
	}
	ip, err := containerIPv4()
	if err != nil {
		t.Skip("no non-loopback IPv4 here:", err)
	}
	s := &a2sStrategy{port: serveA2S(t, ip+":0"), host: "loopback"}
	if _, err := s.Collect(); err == nil {
		t.Error("loopback-only query reached a container-bound server")
	}
}
