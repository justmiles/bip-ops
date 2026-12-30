package main

import (
	"context"
	"log/slog"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	slog.SetDefault(slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	})))

	if len(os.Args) > 1 && os.Args[1] == "rcon" {
		os.Exit(rconCLI(os.Args[2:]))
	}

	gameserver := os.Getenv("BIPOPS_GAMESERVER")
	if gameserver == "" || gameserver == "NONE" {
		slog.Info("BIPOPS_GAMESERVER not set, svc-metrics idle")
		idleUntilSignal()
		return
	}

	metricsURL := os.Getenv("BIPOPS_METRICS_URL")
	metricsToken := os.Getenv("BIPOPS_METRICS_TOKEN")

	cfgPath := "/gameservers/" + gameserver + "/.bip-ops.yaml"
	apiSrv := newAPI(loadAPIConfig(gameserver, loadBackupDir(cfgPath), cfgPath))
	go serveAPI(apiSrv)

	cfg, err := loadConfig(cfgPath)
	if err != nil {
		slog.Warn("config load failed, strategy: none", "error", err)
	}

	r := &reporter{interval: 30 * time.Second, url: metricsURL, token: metricsToken}
	name := "none"
	if cfg != nil && cfg.Ready != nil && cfg.Ready.Timeout != "" {
		r.probeGiveUp = parseDuration(cfg.Ready.Timeout, 0)
		if r.probeGiveUp <= 0 {
			slog.Warn("ready.timeout is not a positive duration; using the default", "timeout", cfg.Ready.Timeout, "default", probeTimeout)
		}
	}
	if cfg != nil && cfg.Strategy != "" && cfg.Strategy != "none" {
		r.interval = parseDuration(cfg.Interval, r.interval)
		strat, err := newStrategy(cfg)
		if err != nil {
			slog.Error("strategy init failed", "strategy", cfg.Strategy, "error", err)
			os.Exit(1)
		}
		r.strat, name = strat, strat.Name()
	} else if cfg != nil && cfg.Ready != nil && cfg.Ready.LogPattern != "" {
		// Ready-only: no player count yet, but the boot-complete line is known.
		r.readyOnly = newReadyWatcher(cfg)
		name = "none (ready from log)"
	}

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer cancel()

	slog.Info("svc-metrics started", "game", gameserver, "strategy", name, "interval", r.interval)

	timer := time.NewTimer(0)
	defer timer.Stop()

	for {
		select {
		case <-ctx.Done():
			slog.Info("svc-metrics stopping")
			return
		case <-timer.C:
			timer.Reset(r.tick())
		}
	}
}

// sleepN sleeps for n seconds. Used by logregex retry loop.
func sleepN(n int) {
	time.Sleep(time.Duration(n) * time.Second)
}

// idleUntilSignal blocks until the process receives SIGTERM/SIGINT. Unlike a
// bare `select {}`, it does not trip Go's "all goroutines are asleep - deadlock"
// panic, so the service idles cleanly (no s6 restart loop) when no game is set.
func idleUntilSignal() {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()
	<-ctx.Done()
}
