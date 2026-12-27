package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexEmpyrion drives the shipped gameservers/empyrion/.bip-ops.yaml count_pattern
// and ready pattern. The ready line and the players= 0 status line are from a live
// v1.21 (5264) server; the players= 3 line is the same line with another count (no
// client joined during the test). Until a real join log replaces it, the game ships with
// strategy: none so idle shutoff cannot stop a populated server on a wrong count of 0.
func TestLogregexEmpyrion(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/empyrion/.bip-ops.yaml")
	must(t, err)
	var doc struct {
		Metrics struct {
			Strategy string         `yaml:"strategy"`
			Logregex LogregexConfig `yaml:"logregex"`
			Ready    ReadyConfig    `yaml:"ready"`
		} `yaml:"metrics"`
	}
	must(t, yaml.Unmarshal(raw, &doc))
	if doc.Metrics.Strategy != "none" {
		t.Fatalf("empyrion strategy = %q; keep it none until a real join log proves count_pattern (then replace the players= 3 sample with that line)", doc.Metrics.Strategy)
	}
	lr := doc.Metrics.Logregex
	if lr.CountPattern == "" {
		t.Fatal("empyrion must set logregex.count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("Starting Empyrion (5264 v1.21): world 'BipOpsWorld'\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine("27-06:37:34.219 06_37 -LOG- Server started listening on port 30000")
	appendLine("27-06:37:47.508 06_37 -LOG- New reserve PfServer (PID 988) ready after 11.5 seconds - count is now: 1")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from the reserve playfield server line")

	appendLine("27-06:39:22.509 06_39 -LOG- INFO: Uptime=00h02m 60.529 1879 heap= 279MB fps=39.9 players= 3 pfs=r0/i1/a2 ticks=988 nwqueue=")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 3 }, "count==3 from the status line")

	appendLine("27-06:40:22.509 06_40 -LOG- INFO: Uptime=00h03m 60.529 1879 heap= 280MB fps=39.9 players= 0 pfs=r0/i1/a0 ticks=1021 nwqueue=")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 from the status line")

	sm, _ := s.Collect()
	if len(sm.PlayerNames) != 0 {
		t.Fatalf("count-only strategy must not report names, got %v", sm.PlayerNames)
	}
}
