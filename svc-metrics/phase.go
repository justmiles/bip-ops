package main

import (
	"os"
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
func samplePhase(ready bool) string {
	if ready {
		return "ready"
	}
	if fi, err := os.Stat(initLogFile); err == nil && time.Since(fi.ModTime()) < initQuietWindow {
		return "updating"
	}
	return "starting"
}
