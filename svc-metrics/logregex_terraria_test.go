package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexTerraria drives the shipped gameservers/terraria/.bip-ops.yaml
// patterns with log lines captured from a live Terraria 1.4.6.2 server.
func TestLogregexTerraria(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/terraria/.bip-ops.yaml")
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
	must(t, os.WriteFile(logPath, []byte("Listening on port 7777\n"), 0o644))

	s := newLogregexStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine(": Server started")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from : Server started")

	appendLine("127.0.0.1:36856 is connecting...")
	appendLine("BipTester has joined.")
	// The console prompt can prefix a line after a command was run.
	appendLine(": Bip Tester Two has joined.")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 after two joins")

	// Chat must not change the count.
	appendLine("<BipTester> Mallory has joined.")
	appendLine(": <BipTester> Mallory has left.")

	sm, _ := s.Collect()
	names := map[string]bool{}
	for _, n := range sm.PlayerNames {
		names[n] = true
	}
	if len(sm.PlayerNames) != 2 || !names["BipTester"] || !names["Bip Tester Two"] {
		t.Fatalf("expected [BipTester, Bip Tester Two], got %v", sm.PlayerNames)
	}

	appendLine("BipTester has left.")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 1 }, "count==1 after leave")
	appendLine(": Bip Tester Two has left.")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 after both left")
}
