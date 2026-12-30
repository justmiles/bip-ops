package main

import (
	"log/slog"
	"time"
)

// bootInterval is how often to report until the game is ready.
const bootInterval = 5 * time.Second

// reporter samples the game and publishes its phase and player count.
type reporter struct {
	strat Strategy // nil for games with no readiness probe
	// readyOnly, set only when strat is nil, reports whether the game has
	// logged its ready line. It moves the phase to "ready" but never sets
	// server_ready: the player count is unknown, so idle shutoff stays off.
	readyOnly func() bool
	interval  time.Duration
	// probeGiveUp replaces probeTimeout when set (ready.timeout).
	probeGiveUp time.Duration
	url         string
	token       string

	probed bool // the probe has seen the game ready at least once
}

// tick publishes one sample and returns how long to wait for the next.
func (r *reporter) tick() time.Duration {
	var sample Sample
	giveUp := noProbeSettle
	if r.strat != nil {
		giveUp = r.probeTimeout()
		s, err := r.strat.Collect()
		switch {
		case err != nil && r.probed:
			// Skip the push: a failed probe must never read as zero players.
			slog.Warn("collect failed", "strategy", r.strat.Name(), "error", err)
			return r.interval
		case err != nil:
			slog.Debug("game not answering yet", "strategy", r.strat.Name(), "error", err)
		default:
			sample = s
			r.probed = r.probed || s.ServerReady
		}
	}

	logReady := false
	if r.strat == nil && r.readyOnly != nil {
		giveUp = r.probeTimeout()
		logReady = r.readyOnly()
	}

	phase := bootPhase(sample.ServerReady || logReady, giveUp)
	slog.Debug("sample", "phase", phase, "players", sample.ActivePlayerCount, "ready", sample.ServerReady)
	updatePrometheus(sample)
	setAPIPhase(phase)
	if r.url != "" && r.token != "" {
		if err := pushMetrics(r.url, r.token, sample, phase); err != nil {
			slog.Warn("push failed", "error", err)
		}
	}

	if phase != "ready" {
		return bootInterval
	}
	return r.interval
}

// probeTimeout is how long after launch the phase turns "ready" with no
// probe answer or ready line: the game's ready.timeout, else probeTimeout.
func (r *reporter) probeTimeout() time.Duration {
	if r.probeGiveUp > 0 {
		return r.probeGiveUp
	}
	return probeTimeout
}
