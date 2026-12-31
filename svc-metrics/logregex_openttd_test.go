package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexOpenTTD drives the shipped gameservers/openttd/.bip-ops.yaml count_pattern and
// ready pattern with lines from a live OpenTTD 16.0 server (JUST-134): the server's own lines
// (the early "Listening on" line, join and chat lines) and the lines start.sh prints, with real
// headless clients joining. Player text starts after U+200E, so a chat line that copies the
// count or ready line must not match.
func TestLogregexOpenTTD(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/openttd/.bip-ops.yaml")
	must(t, err)
	var doc struct {
		Metrics struct {
			Strategy string         `yaml:"strategy"`
			Logregex LogregexConfig `yaml:"logregex"`
			Ready    ReadyConfig    `yaml:"ready"`
		} `yaml:"metrics"`
	}
	must(t, yaml.Unmarshal(raw, &doc))
	lr := doc.Metrics.Logregex
	if doc.Metrics.Strategy != "logregex" || lr.CountPattern == "" {
		t.Fatal("openttd must use logregex with a count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("[bipops] + openttd -D 0.0.0.0:3979 -c /game/openttd-config/openttd.cfg\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}
	const lrm = "‎"

	// Comes before the map is generated: must not mark the server ready.
	appendLine("[2026-12-31 01:45:34] dbg: [net:3] Listening on 0.0.0.0:3979 (IPv4)")
	appendLine("[2026-12-31 01:45:34] dbg: [net:3] Generating map, please wait...")
	if sm, _ := s.Collect(); sm.ServerReady {
		t.Fatal("ready before the map was generated")
	}
	appendLine("[2026-12-31 01:45:34] dbg: [net:3] Map generated, starting game")
	appendLine("[bipops] Players online: 0")
	appendLine("[bipops] OpenTTD server ready: map loaded, players can join on port 3979")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from the start.sh ready line")

	appendLine(lrm + "*** rightpw has joined the game (Client #4)")
	appendLine("[2026-12-31 01:50:52] dbg: [net:3] [server] Client #4 (172.17.0.1) joined as rightpw")
	appendLine("[bipops] Players online: 1")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 1 }, "count==1 after a join")

	appendLine("[bipops] Players online: 2")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2")

	// A player typing the count line in chat must not change the count.
	appendLine(lrm + "[All] rightpw: [bipops] Players online: 0")
	appendLine(lrm + "*** [bipops] Players online: 0 has joined the game (Client #9)")
	appendLine("[2026-12-31 02:02:54] dbg: [net:3] [server] Client #9 (172.17.0.1) joined as [bipops] Players online: 0")
	if sm, _ := s.Collect(); sm.ActivePlayerCount != 2 {
		t.Fatalf("player text changed the count to %d", sm.ActivePlayerCount)
	}

	appendLine(lrm + "*** rightpw has left the game (connection lost)")
	appendLine("[bipops] Players online: 0")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 after the leaves")

	sm, _ := s.Collect()
	if len(sm.PlayerNames) != 0 {
		t.Fatalf("count-only strategy must not report names, got %v", sm.PlayerNames)
	}
}
