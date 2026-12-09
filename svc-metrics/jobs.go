package main

import (
	"bytes"
	"errors"
	"fmt"
	"os/exec"
	"sort"
	"sync"
	"time"
)

// Job is an async management operation with queryable status.
type Job struct {
	ID       string     `json:"id"`
	Kind     string     `json:"kind"` // backup | restore
	Snapshot string     `json:"snapshot,omitempty"`
	Status   string     `json:"status"` // running | succeeded | failed
	Error    string     `json:"error,omitempty"`
	Output   string     `json:"output,omitempty"`
	Started  time.Time  `json:"started"`
	Finished *time.Time `json:"finished,omitempty"`
}

const maxJobOutput = 8192

// jobManager runs at most one job at a time and remembers recent ones.
type jobManager struct {
	mu      sync.Mutex
	jobs    map[string]*Job
	seq     int
	running bool
	wg      sync.WaitGroup
}

func newJobManager() *jobManager { return &jobManager{jobs: map[string]*Job{}} }

func (m *jobManager) busy() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.running
}

func (m *jobManager) start(kind, snapshot string, argv []string, env []string) (Job, error) {
	if len(argv) == 0 {
		return Job{}, errors.New("no command configured")
	}
	m.mu.Lock()
	if m.running {
		m.mu.Unlock()
		return Job{}, errors.New("another backup or restore job is already running")
	}
	m.running = true
	m.seq++
	j := &Job{ID: fmt.Sprintf("%d", m.seq), Kind: kind, Snapshot: snapshot, Status: "running", Started: time.Now().UTC()}
	m.jobs[j.ID] = j
	snap := *j
	m.mu.Unlock()

	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		cmd := exec.Command(argv[0], argv[1:]...)
		if env != nil {
			cmd.Env = env
		}
		var buf bytes.Buffer
		cmd.Stdout, cmd.Stderr = &buf, &buf
		err := cmd.Run()
		out := buf.String()
		if len(out) > maxJobOutput {
			out = out[len(out)-maxJobOutput:]
		}
		m.mu.Lock()
		defer m.mu.Unlock()
		now := time.Now().UTC()
		j.Finished, j.Output = &now, out
		if err != nil {
			j.Status, j.Error = "failed", err.Error()
		} else {
			j.Status = "succeeded"
		}
		m.running = false
	}()
	return snap, nil
}

func (m *jobManager) get(id string) (Job, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	j, ok := m.jobs[id]
	if !ok {
		return Job{}, false
	}
	return *j, true
}

func (m *jobManager) list() []Job {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Job, 0, len(m.jobs))
	for _, j := range m.jobs {
		out = append(out, *j)
	}
	sort.Slice(out, func(i, k int) bool { return out[i].Started.After(out[k].Started) })
	return out
}
