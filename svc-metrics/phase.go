package main

import (
	"os"
	"sync"
	"time"
)

// initLogFile is the s6-log output of the init services (configure, update-*).
const initLogFile = "/var/log/init/current"

// initQuietWindow is how long the init log must be silent before the game is
// considered to be booting rather than still updating.
const initQuietWindow = 20 * time.Second

// samplePhase reports where the game server is in its boot: "ready" once the
// strategy sees it connectable, "updating" while init services are still
// writing logs, otherwise "starting".
//
// The phase only moves forward (updating -> ready): quiet stretches in the
// init log while a download runs, or a transient failed probe, must not make
// it fall back to "starting".
func samplePhase(ready bool) string {
	phaseMu.Lock()
	defer phaseMu.Unlock()
	if ready {
		phaseLatch = "ready"
	}
	if phaseLatch == "ready" {
		return "ready"
	}
	if phaseLatch == "updating" {
		return "updating"
	}
	if fi, err := os.Stat(initLogFile); err == nil && time.Since(fi.ModTime()) < initQuietWindow {
		phaseLatch = "updating"
		return "updating"
	}
	return "starting"
}

var (
	phaseMu    sync.Mutex
	phaseLatch string
)
