package main

import (
	"log/slog"
	"time"
)

// bootInterval is how often to report until the game is ready.
const bootInterval = 5 * time.Second

// reporter samples the game and publishes its phase and player count.
type reporter struct {
	strat    Strategy // nil for games with no readiness probe
	interval time.Duration
	url      string
	token    string

	probed bool // the probe has seen the game ready at least once
}

// tick publishes one sample and returns how long to wait for the next.
func (r *reporter) tick() time.Duration {
	var sample Sample
	giveUp := noProbeSettle
	if r.strat != nil {
		giveUp = probeTimeout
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

	phase := bootPhase(sample.ServerReady, giveUp)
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
