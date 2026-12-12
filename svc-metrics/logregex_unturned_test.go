package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexUnturned drives the shipped gameservers/unturned/.bip-ops.yaml
// patterns with log lines captured from a live Unturned server.
func TestLogregexUnturned(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/unturned/.bip-ops.yaml")
	must(t, err)
	var doc struct {
		Metrics struct {
			Logregex LogregexConfig `yaml:"logregex"`
			Ready    ReadyConfig    `yaml:"ready"`
		} `yaml:"metrics"`
	}
	must(t, yaml.Unmarshal(raw, &doc))
	lr := doc.Metrics.Logregex

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("Loading level: 100%\n"), 0o644))

	s := newLogregexStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from Loading level: 100%")

	appendLine("Connecting: PlayerID: 76561198813665297 Name: justMiles Character: justMiles")
	appendLine("Connecting: PlayerID: 76561190000000002 Name: Some Steam Name Character: Bob The Builder")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 after two joins")

	// Gameplay chatter must not change the count.
	appendLine("justMiles [justMiles] was mauled by a zombie!")

	sm, _ := s.Collect()
	names := map[string]bool{}
	for _, n := range sm.PlayerNames {
		names[n] = true
	}
	if !names["justMiles"] || !names["Bob The Builder"] {
		t.Fatalf("expected character names, got %v", sm.PlayerNames)
	}

	appendLine("Disconnecting: PlayerID: 76561198813665297 Name: justMiles Character: justMiles")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 1 }, "count==1 after leave")
}
