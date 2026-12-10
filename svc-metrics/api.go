package main

import (
	"crypto/subtle"
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"sync/atomic"
)

// apiConfig holds the paths and commands the management API works with.
// Everything is overridable so handlers and scripts can be tested in a tmpdir.
type apiConfig struct {
	Game         string
	SnapshotRoot string // rsnapshot snapshot_root
	BackupDir    string // game backupdir (live data)
	YAMLPath     string // .bip-ops.yaml of the running game
	Token        string // optional bearer token for /api/*
	RestoreCmd   []string
	BackupCmd    []string
	StartedFlag  string // backup and restore wait for this file; empty = no wait
}

// Default listen addresses. With a bearer token configured the API binds on
// all interfaces so the platform can reach it over the node's private address;
// without one it stays on loopback (fail closed).
const (
	defaultAPIAddr      = "0.0.0.0:9091"
	defaultAPIAddrNoTok = "127.0.0.1:9091"
)

func loadAPIConfig(game, backupDir, yamlPath string) *apiConfig {
	return &apiConfig{
		Game:         game,
		SnapshotRoot: envOr("BIPOPS_SNAPSHOT_ROOT", "/backups/snapshots"),
		BackupDir:    backupDir,
		YAMLPath:     yamlPath,
		Token:        os.Getenv("BIPOPS_API_TOKEN"),
		RestoreCmd:   []string{"/usr/bin/bip-restore"},
		BackupCmd:    []string{"s6-setuidgid", "bipops", "/usr/bin/rsnapshot", "-c", "/etc/rsnapshot.conf", "latest"},
		StartedFlag:  startedFlag(),
	}
}

func envOr(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

// apiState is the live server data reported next to the metrics.
var (
	apiPhase atomic.Value // string
)

func setAPIPhase(p string) { apiPhase.Store(p) }

type api struct {
	cfg  *apiConfig
	jobs *jobManager
}

func newAPI(cfg *apiConfig) *api {
	return &api{cfg: cfg, jobs: newJobManager()}
}

// handler builds the single mux served on the metrics port.
func (a *api) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /metrics", handleMetrics)
	mux.HandleFunc("GET /api/status", a.auth(a.handleStatus))
	mux.HandleFunc("GET /api/backups", a.auth(a.handleListBackups))
	mux.HandleFunc("POST /api/backups", a.auth(a.afterLaunch(a.handleBackupNow)))
	mux.HandleFunc("POST /api/backups/{name}/restore", a.auth(a.afterLaunch(a.handleRestore)))
	mux.HandleFunc("GET /api/backups/{name}/export", a.auth(a.handleExport))
	mux.HandleFunc("GET /api/jobs", a.auth(a.handleListJobs))
	mux.HandleFunc("GET /api/jobs/{id}", a.auth(a.handleGetJob))
	return mux
}

// afterLaunch refuses work that reads or writes game files while they are still
// being installed or updated.
func (a *api) afterLaunch(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if a.cfg.StartedFlag != "" {
			if _, err := os.Stat(a.cfg.StartedFlag); err != nil {
				writeJSON(w, http.StatusConflict, map[string]string{"error": "server is still updating"})
				return
			}
		}
		next(w, r)
	}
}

func (a *api) auth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if a.cfg.Token != "" {
			got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
			if subtle.ConstantTimeCompare([]byte(got), []byte(a.cfg.Token)) != 1 {
				writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"})
				return
			}
		}
		next(w, r)
	}
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	if err := json.NewEncoder(w).Encode(v); err != nil {
		slog.Warn("write json failed", "error", err)
	}
}

func (a *api) handleStatus(w http.ResponseWriter, _ *http.Request) {
	phase, _ := apiPhase.Load().(string)
	writeJSON(w, http.StatusOK, map[string]any{
		"game":                a.cfg.Game,
		"phase":               phase,
		"active_player_count": atomicPlayerCount.Load(),
		"server_ready":        atomicServerReady.Load() == 1,
		"backupdir":           a.cfg.BackupDir,
		"busy":                a.jobs.busy(),
	})
}

func (a *api) handleListBackups(w http.ResponseWriter, _ *http.Request) {
	snaps, err := listSnapshots(a.cfg.SnapshotRoot)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"backups": snaps})
}

func (a *api) handleBackupNow(w http.ResponseWriter, _ *http.Request) {
	job, err := a.jobs.start("backup", "", a.cfg.BackupCmd, nil)
	if err != nil {
		writeJSON(w, http.StatusConflict, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (a *api) handleRestore(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !validSnapshotName(name) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid snapshot name"})
		return
	}
	if !snapshotExists(a.cfg.SnapshotRoot, name) {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "snapshot not found"})
		return
	}
	cmd := append(append([]string{}, a.cfg.RestoreCmd...), name)
	job, err := a.jobs.start("restore", name, cmd, nil)
	if err != nil {
		writeJSON(w, http.StatusConflict, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (a *api) handleListJobs(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"jobs": a.jobs.list()})
}

func (a *api) handleGetJob(w http.ResponseWriter, r *http.Request) {
	j, ok := a.jobs.get(r.PathValue("id"))
	if !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "job not found"})
		return
	}
	writeJSON(w, http.StatusOK, j)
}

// serveAPI serves the management API (and /metrics) on one port.
func serveAPI(a *api) {
	def := defaultAPIAddr
	if a.cfg.Token == "" {
		def = defaultAPIAddrNoTok
	}
	addr := envOr("BIPOPS_API_ADDR", def)
	if a.cfg.Token == "" && !strings.HasPrefix(addr, "127.0.0.1:") && !strings.HasPrefix(addr, "localhost:") {
		slog.Warn("BIPOPS_API_TOKEN not set; forcing management API to loopback", "requested", addr)
		addr = defaultAPIAddrNoTok
	}
	slog.Info("api endpoint listening", "addr", addr)
	if err := http.ListenAndServe(addr, a.handler()); err != nil {
		slog.Error("api server error", "error", err)
	}
}
