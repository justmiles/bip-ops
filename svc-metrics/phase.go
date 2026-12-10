package main

import (
	"os"
	"sync"
	"time"
)

// defaultStartedFlag is touched by bip-ops.sh when it launches the game.
const defaultStartedFlag = "/run/bipops-game-started"

const (
	// probeTimeout is how long after launch a game whose probe has never
	// answered is reported ready anyway, so a broken probe cannot leave the
	// server "starting" forever.
	probeTimeout = 10 * time.Minute

	// noProbeSettle is the same wait for games with no readiness probe.
	noProbeSettle = 30 * time.Second
)

var (
	phaseMu    sync.Mutex
	phaseReady bool
)

func startedFlag() string { return envOr("BIPOPS_GAME_STARTED_FLAG", defaultStartedFlag) }

// bootPhase reports where the game server is in its boot: "updating" until the
// game is launched, then "starting" until it is "ready". Ready latches, so a
// transient failed probe cannot move the phase backwards.
//
// A "ready" reached by giveUp rather than by a probe says nothing about the
// player count; callers keep server_ready false for it, which exempts the
// server from idle shutoff.
func bootPhase(probeReady bool, giveUp time.Duration) string {
	phaseMu.Lock()
	defer phaseMu.Unlock()
	if probeReady {
		phaseReady = true
	}
	if phaseReady {
		return "ready"
	}
	fi, err := os.Stat(startedFlag())
	if err != nil {
		return "updating"
	}
	if time.Since(fi.ModTime()) >= giveUp {
		phaseReady = true
		return "ready"
	}
	return "starting"
}
