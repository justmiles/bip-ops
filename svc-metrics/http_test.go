package main

import (
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
)

// Body captured from a Rising World 0.9.4.5 dedicated server (GET / on the
// query port, game port - 1).
const risingWorldQuery = `{"version": "0.9.4.5","legacy": false,"ip": "","port": 4255,"steamid": 76561197960265728,"contact": "","name": "BenderTest","map": "New World","os": "LinuxServer","uptime": 78,"visible": true,"locked": false,"whitelist": false,"pvp": true,"pve": true,"gamemode": 0,"peaceful": false,"maxplayers": 64,"playercount": 3,"mods": false}`

func TestParseHTTPPlayers(t *testing.T) {
	n, err := parseHTTPPlayers([]byte(risingWorldQuery), "playercount")
	if err != nil || n != 3 {
		t.Fatalf("got %d, %v; want 3", n, err)
	}
	for _, tc := range []struct{ name, body string }{
		{"missing field", `{"players": 2}`},
		{"not a number", `{"playercount": "2"}`},
		{"negative", `{"playercount": -1}`},
		{"not json", `<html>`},
	} {
		if _, err := parseHTTPPlayers([]byte(tc.body), "playercount"); err == nil {
			t.Errorf("%s: expected error", tc.name)
		}
	}
}

func TestHTTPStrategyCollect(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		_, _ = w.Write([]byte(risingWorldQuery))
	}))
	defer srv.Close()
	_, portStr, _ := net.SplitHostPort(srv.Listener.Addr().String())
	port, _ := strconv.Atoi(portStr)

	s := newHTTPStrategy(port, "", "playercount")
	got, err := s.Collect()
	if err != nil {
		t.Fatal(err)
	}
	if got.ActivePlayerCount != 3 || !got.ServerReady {
		t.Fatalf("got %+v", got)
	}

	if _, err := newHTTPStrategy(port, "/missing", "playercount").Collect(); err == nil {
		t.Fatal("expected error for 404")
	}
}

func TestNewStrategyHTTP(t *testing.T) {
	t.Setenv("RW_QUERY_PORT", "4254")
	s, err := newStrategy(&MetricsConfig{Strategy: "http", HTTP: &HTTPConfig{PortEnv: "RW_QUERY_PORT", PlayersField: "playercount"}})
	if err != nil {
		t.Fatal(err)
	}
	if hs := s.(*httpStrategy); hs.url != "http://127.0.0.1:4254/" {
		t.Fatalf("url = %s", hs.url)
	}
	if _, err := newStrategy(&MetricsConfig{Strategy: "http"}); err == nil {
		t.Fatal("expected error without http block")
	}
	if _, err := newStrategy(&MetricsConfig{Strategy: "http", HTTP: &HTTPConfig{PortEnv: "RW_QUERY_PORT"}}); err == nil {
		t.Fatal("expected error without players_field")
	}
}
