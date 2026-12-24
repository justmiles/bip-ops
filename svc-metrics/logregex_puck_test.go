package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexPuck drives the shipped gameservers/puck/.bip-ops.yaml count_pattern.
// The ready line is from a live B1692 server; the join and leave lines follow the
// format string in the decompiled ServerManager (no client joined during the test).
func TestLogregexPuck(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/puck/.bip-ops.yaml")
	must(t, err)
	var doc struct {
		Metrics struct {
			Logregex LogregexConfig `yaml:"logregex"`
			Ready    ReadyConfig    `yaml:"ready"`
		} `yaml:"metrics"`
	}
	must(t, yaml.Unmarshal(raw, &doc))
	lr := doc.Metrics.Logregex
	if lr.CountPattern == "" {
		t.Fatal("puck must set logregex.count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("[BipOps] Players online 0/12\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine("[2026-12-24 12:31:28.040] [INFO] [ServerReadinessManager] Puck B1692 is ready to accept clients on 68.63.244.35:30609!")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from ServerReadinessManager")

	appendLine("[2026-12-24 12:40:01.000] [INFO] [ServerManager] Client connected (1) 1/12")
	appendLine("[2026-12-24 12:40:05.000] [INFO] [ServerManager] Client connected (2) 2/12")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 after two joins")

	appendLine("[2026-12-24 12:40:06.000] [INFO] [BackendTransportManager] Sending request message serverMatchCreate ({\"gameMode\":\"public\"})")
	appendLine("[2026-12-24 12:41:00.000] [INFO] [ServerManager] Client disconnected (1) 1/12")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 1 }, "count==1 after a leave")

	// A relaunch in the same container prints the BipOps baseline line.
	appendLine("[BipOps] Players online 0/12")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 after relaunch baseline")

	sm, _ := s.Collect()
	if len(sm.PlayerNames) != 0 {
		t.Fatalf("count-only strategy must not report names, got %v", sm.PlayerNames)
	}
}
