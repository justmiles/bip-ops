package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

type fakeStrategy struct {
	sample Sample
	err    error
}

func (f *fakeStrategy) Name() string             { return "fake" }
func (f *fakeStrategy) Collect() (Sample, error) { return f.sample, f.err }

func resetPhase() {
	phaseMu.Lock()
	defer phaseMu.Unlock()
	phaseReady = false
}

func launchGame(t *testing.T, flag string, ago time.Duration) {
	t.Helper()
	if err := os.WriteFile(flag, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	at := time.Now().Add(-ago)
	if err := os.Chtimes(flag, at, at); err != nil {
		t.Fatal(err)
	}
}

// capture returns a reporter that records what it pushes.
func capture(t *testing.T, strat Strategy) (*reporter, *[]MetricsPayload, string) {
	t.Helper()
	resetPhase()
	t.Cleanup(resetPhase)
	flag := filepath.Join(t.TempDir(), "started")
	t.Setenv("BIPOPS_GAME_STARTED_FLAG", flag)

	var got []MetricsPayload
	srv := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		var p MetricsPayload
		if err := json.NewDecoder(r.Body).Decode(&p); err != nil {
			t.Error(err)
		}
		got = append(got, p)
	}))
	t.Cleanup(srv.Close)
	return &reporter{strat: strat, interval: 30 * time.Second, url: srv.URL, token: "t"}, &got, flag
}

func TestBootPhasesWithProbe(t *testing.T) {
	strat := &fakeStrategy{err: errors.New("down")}
	r, got, flag := capture(t, strat)

	if next := r.tick(); next != bootInterval {
		t.Errorf("next = %v, want %v", next, bootInterval)
	}
	launchGame(t, flag, 0)
	r.tick()
	strat.err, strat.sample = nil, Sample{ServerReady: true, ActivePlayerCount: 2}
	if next := r.tick(); next != 30*time.Second {
		t.Errorf("next = %v, want the configured interval", next)
	}
	strat.err = errors.New("blip")
	r.tick()

	want := []string{"updating", "starting", "ready"}
	if len(*got) != len(want) {
		t.Fatalf("pushes = %d, want %d (a failed probe after ready must not push)", len(*got), len(want))
	}
	for i, p := range *got {
		if p.Phase != want[i] || p.ServerReady != (want[i] == "ready") {
			t.Errorf("push %d = %q ready=%v, want %q", i, p.Phase, p.ServerReady, want[i])
		}
	}
}

// Ready without a probe must not claim server_ready, or an unknown player count
// would read as zero and the server would be shut off as idle.
func TestReadyWithoutProbeNeverClaimsPlayerCount(t *testing.T) {
	for name, tc := range map[string]struct {
		strat Strategy
		ago   time.Duration
	}{
		"no probe":     {nil, noProbeSettle},
		"broken probe": {&fakeStrategy{err: errors.New("down")}, probeTimeout},
	} {
		t.Run(name, func(t *testing.T) {
			r, got, flag := capture(t, tc.strat)
			launchGame(t, flag, tc.ago)
			r.tick()
			if p := (*got)[0]; p.Phase != "ready" || p.ServerReady {
				t.Errorf("push = %q ready=%v, want ready phase with server_ready false", p.Phase, p.ServerReady)
			}
		})
	}
}
