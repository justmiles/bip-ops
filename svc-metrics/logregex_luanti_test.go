package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexLuanti drives the shipped gameservers/luanti/.bip-ops.yaml count_pattern and
// ready pattern with lines from a live Luanti 5.18.1 server (JUST-132): the server's own
// join/leave lines, each followed by the count line start.sh's log filter printed for it,
// with real headless clients joining and leaving.
func TestLogregexLuanti(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/luanti/.bip-ops.yaml")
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
		t.Fatal("luanti must use logregex with a count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("[bipops] Players online: 0\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine("2026-12-30 23:43:43: ACTION[Main]: World at [/game/luanti-data/world]")
	appendLine("2026-12-30 23:43:43: ACTION[Main]: Server for gameid=\"mineclone2\" listening on [::]:30000.")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from the listening line")

	appendLine("2026-12-30 23:47:28: ACTION[Server]: alice [::ffff:172.17.0.1] joins game. List of players: alice")
	appendLine("[bipops] Players online: 1")
	appendLine("2026-12-30 23:47:34: ACTION[Server]: bob [::ffff:172.17.0.1] joins game. List of players: alice bob")
	appendLine("[bipops] Players online: 2")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 after two joins")

	appendLine("2026-12-30 23:48:31: ACTION[Server]: bob leaves game. List of players: alice ")
	appendLine("[bipops] Players online: 1")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 1 }, "count==1 after a leave")

	// start.sh prints a 0 at every launch, so a relaunch never keeps a stale count.
	appendLine("[bipops] Players online: 0")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 after the launch baseline")

	sm, _ := s.Collect()
	if len(sm.PlayerNames) != 0 {
		t.Fatalf("count-only strategy must not report names, got %v", sm.PlayerNames)
	}
}
