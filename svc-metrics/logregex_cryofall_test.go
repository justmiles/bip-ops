package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexCryoFall drives the shipped gameservers/cryofall/.bip-ops.yaml
// count_pattern with log lines captured from a live CryoFall v1.33.1.15 server.
func TestLogregexCryoFall(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/cryofall/.bip-ops.yaml")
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
		t.Fatal("cryofall must set logregex.count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("24.12.26 03:32:11.337 [IMP] Created network server: UDP network server\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine("24.12.26 03:32:11.353 [IMP] UDPServer: Socket-server listening on 0.0.0.0:6000 (UDP)")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from UDPServer listening")

	appendLine("24.12.26 03:32:27.943 [DEV] Server performance stats: (time format - in ms, average (highest))")
	appendLine("**players_online_count: 0.5 (2)")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 from window highest")

	// Other stats with the same shape must not change the count.
	appendLine("total_characters_count: 5209 (5209)")
	appendLine("*gameloop_time_between_frames_ms: 25 (25.06)")
	appendLine("**players_online_count: 0 (0)")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 after empty window")

	sm, _ := s.Collect()
	if len(sm.PlayerNames) != 0 {
		t.Fatalf("count-only strategy must not report names, got %v", sm.PlayerNames)
	}
}
