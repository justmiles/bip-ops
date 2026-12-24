package main

import (
	"os"
	"path/filepath"
	"testing"

	"gopkg.in/yaml.v3"
)

// TestLogregexBeastsOfBermuda drives the shipped gameservers/beastsofbermuda/.bip-ops.yaml
// count_pattern and ready pattern with log lines captured from a live server
// (Steam build 27636487). Player counts above 0 are synthetic: no client joined yet.
func TestLogregexBeastsOfBermuda(t *testing.T) {
	raw, err := os.ReadFile("../gameservers/beastsofbermuda/.bip-ops.yaml")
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
		t.Fatal("beastsofbermuda must set logregex.count_pattern")
	}

	logPath := filepath.Join(t.TempDir(), "current")
	must(t, os.WriteFile(logPath, []byte("[2026.12.24-08.44.27:095][ 34]LogServerSave: INFO: Setting Server save tick timer to 30 seconds.\n"), 0o644))

	s := newLogregexCountStrategy(logPath, lr.JoinPattern, lr.LeavePattern, lr.CountPattern, lr.ReportNames, &doc.Metrics.Ready).(*logregexStrategy)
	appendLine := func(line string) {
		f, err := os.OpenFile(logPath, os.O_APPEND|os.O_WRONLY, 0o644)
		must(t, err)
		_, err = f.WriteString(line + "\n")
		must(t, err)
		must(t, f.Close())
	}

	appendLine("[2026.12.24-08.44.31:774][ 34]LogServerSave: Finished loading server data, game is now broadcasting online. Your server ID is: 179810152500897.")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ServerReady }, "ready from broadcasting online")

	appendLine("[2026.12.24-08.49.32:411][975]LogBeastsOfBermuda: Memory heartbeat: Uptime=5min Players=3 UsedPhysical=1794MB PeakPhysical=3346MB UsedVirtual=11589MB PeakVirtual=11603MB AvailablePhysical=218326MB Actors=2685 UObjectSlots=94728")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 3 }, "count==3 from heartbeat")

	// The DonNav heartbeat printed next to it must not change the count.
	appendLine("[2026.12.24-08.49.32:411][975]LogBeastsOfBermuda: DonNav heartbeat: Queries=0 SearchVoxels=0 LargestQueryVoxels=0 SearchMem=0.0MB NavCacheEntries=0")
	appendLine("[2026.12.24-08.54.32:411][975]LogBeastsOfBermuda: Memory heartbeat: Uptime=10min Players=0 UsedPhysical=1794MB PeakPhysical=3346MB")
	waitFor(t, func() bool { sm, _ := s.Collect(); return sm.ActivePlayerCount == 0 }, "count==0 from empty heartbeat")
}
