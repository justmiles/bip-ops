package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestReturnToMoria drives the shipped gameservers/returntomoria/.bip-ops.yaml. The ready
// line and "Players: 0/8" are from a live 1.6.7.219072 server (start.sh copies the console
// to the log); "Players: 2/8" is the same reply with another count (no client joined).
// Until a real join log replaces it, the game ships with strategy: none (ready-only).
func TestReturnToMoria(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/returntomoria/.bip-ops.yaml")
	must(t, err)
	var doc struct {
		Metrics MetricsConfig `yaml:"metrics"`
	}
	must(t, yaml.Unmarshal(raw, &doc))
	m := doc.Metrics
	if m.Strategy != "none" {
		t.Fatalf("returntomoria strategy = %q; keep it none until a real join log proves count_pattern (then replace the Players: 2/8 sample with that line)", m.Strategy)
	}
	if m.Logregex == nil || m.Logregex.CountPattern == "" || m.Ready == nil || m.Ready.LogPattern == "" {
		t.Fatal("returntomoria must keep logregex.count_pattern and ready.log_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("Starting Return to Moria: world 'BipOps Moria World'\n"), 0o644))
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	// Ready-only, as shipped: the config's ready line, read from the game log.
	cfg := m
	cfg.Logregex = &LogregexConfig{LogFile: logPath}
	ready := newReadyWatcher(&cfg)

	s := newLogregexCountStrategy(logPath, "", "", m.Logregex.CountPattern, false, m.Ready).(*logregexStrategy)

	appendLine("Selected the world \"BipOps Moria World\" save file \"MW_8354130F4D49DE3796E8A385CAD9DBF3\".")
	appendLine("Loading the game level...")
	if ready() {
		t.Fatal("ready before the hosting line")
	}
	appendLine("Started hosting the game. Invite code: D-AB12CD-EF34GH")
	waitFor(t, ready, "ready-only watcher sees the hosting line")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "logregex ready from the hosting line")

	appendLine("Players: 2/8")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 2 }, "count==2 from the players reply")
	appendLine("Players: 0/8")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 from the players reply")
}
