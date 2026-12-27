package main

import (
	"bufio"
	"io"
	"log/slog"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
)

type logregexStrategy struct {
	logFile      string
	joinRegex    *regexp.Regexp
	leaveRegex   *regexp.Regexp
	ready        *ReadyConfig
	readyPattern *regexp.Regexp
	reportNames  bool // surface captured keys as player names (opt-in)
	// countRegex, when set, reads the player count from the first capture group
	// of the latest matching line (servers that log a periodic online count
	// instead of join/leave events). It overrides the join/leave tally.
	countRegex *regexp.Regexp

	mu          sync.Mutex
	players     map[string]struct{}
	count       int
	serverReady bool
}

func newLogregexStrategy(logFile, joinPattern, leavePattern string, reportNames bool, ready *ReadyConfig) Strategy {
	return newLogregexCountStrategy(logFile, joinPattern, leavePattern, "", reportNames, ready)
}

// newLogregexCountStrategy is newLogregexStrategy plus an optional count_pattern.
func newLogregexCountStrategy(logFile, joinPattern, leavePattern, countPattern string, reportNames bool, ready *ReadyConfig) Strategy {
	s := &logregexStrategy{
		logFile:     logFile,
		players:     make(map[string]struct{}),
		ready:       ready,
		reportNames: reportNames,
	}
	if joinPattern != "" {
		s.joinRegex = regexp.MustCompile(joinPattern)
	}
	if leavePattern != "" {
		s.leaveRegex = regexp.MustCompile(leavePattern)
	}
	if countPattern != "" {
		s.countRegex = regexp.MustCompile(countPattern)
	}
	if ready != nil && ready.LogPattern != "" {
		s.readyPattern = regexp.MustCompile(ready.LogPattern)
	}

	go s.tailLog()
	return s
}

func (s *logregexStrategy) Name() string { return "logregex" }

func (s *logregexStrategy) Collect() (Sample, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	// Names are opt-in: the capture is often an internal id (e.g. a Steam ID) that
	// must not reach the UI, so by default only the count is reported.
	var names []string
	if s.reportNames {
		names = make([]string, 0, len(s.players))
		for n := range s.players {
			names = append(names, n)
		}
		sort.Strings(names)
	}

	count := len(s.players)
	if s.countRegex != nil {
		count = s.count
	}
	return Sample{
		ActivePlayerCount: count,
		PlayerNames:       names,
		ServerReady:       s.serverReady,
	}, nil
}

// tailLog follows the log file, reopening it when it is rotated or briefly
// disappears. Retries on open failure (file may not exist yet during boot).
func (s *logregexStrategy) tailLog() {
	for {
		if err := s.streamLog(); err != nil {
			slog.Debug("logregex: stream ended, retrying", "error", err)
		}
		// Wait before retry; avoids a tight loop when the file is absent.
		waitForFile(s.logFile, 5)
	}
}

// streamLog reads the log from the beginning, then follows appended lines,
// polling on EOF. Reading from the start (rather than seeking to the end)
// reconstructs the current player set and catches the readiness line even if the
// server became ready before svc-metrics attached. bufio.Scanner cannot follow a
// growing file, so we poll with a bufio.Reader and accumulate partial lines.
// Returns so tailLog can reopen when the log is rotated.
func (s *logregexStrategy) streamLog() error {
	f, err := os.Open(s.logFile)
	if err != nil {
		return err
	}
	defer f.Close()

	startInfo, _ := f.Stat()

	reader := bufio.NewReader(f)
	var pending strings.Builder
	for {
		chunk, rerr := reader.ReadString('\n')
		switch rerr {
		case nil:
			// Complete line (chunk ends in '\n'), completing any held partial.
			pending.WriteString(chunk)
			s.processLine(strings.TrimRight(pending.String(), "\r\n"))
			pending.Reset()
		case io.EOF:
			// Hold any newline-less tail until the rest is written.
			pending.WriteString(chunk)
			if logRotated(s.logFile, startInfo) {
				return nil
			}
			sleepN(1)
		default:
			return rerr
		}
	}
}

// logRotated reports whether the path now resolves to a different file than the
// one we opened (s6-log rotation replaces `current` with a fresh inode).
func logRotated(path string, start os.FileInfo) bool {
	if start == nil {
		return false
	}
	fi, err := os.Stat(path)
	if err != nil {
		return false
	}
	return !os.SameFile(start, fi)
}

func (s *logregexStrategy) processLine(line string) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if s.readyPattern != nil && s.readyPattern.MatchString(line) {
		s.serverReady = true
	}

	if s.countRegex != nil {
		if m := s.countRegex.FindStringSubmatch(line); len(m) > 1 {
			if n, err := strconv.Atoi(m[1]); err == nil && n >= 0 {
				s.count = n
			}
		}
	}

	if s.joinRegex != nil {
		if m := s.joinRegex.FindStringSubmatch(line); m != nil {
			name := captureOrFull(m)
			s.players[name] = struct{}{}
		}
	}

	if s.leaveRegex != nil {
		if m := s.leaveRegex.FindStringSubmatch(line); m != nil {
			name := captureOrFull(m)
			delete(s.players, name)
		}
	}
}

// captureOrFull returns the first capture group if present, else the full match.
func captureOrFull(m []string) string {
	if len(m) > 1 {
		return m[1]
	}
	return m[0]
}

// waitForFile polls until logFile exists, checking every checkSec seconds.
func waitForFile(path string, checkSec int) {
	for {
		if _, err := os.Stat(path); err == nil {
			return
		}
		sleepN(checkSec)
	}
}

// newReadyWatcher follows the game log for ready.log_pattern only, for games
// with strategy none (no proven player source). The log file is the logregex
// block's log_file when one is kept in the config, else the s6 game log.
func newReadyWatcher(cfg *MetricsConfig) func() bool {
	logFile := "/var/log/gameserver/current"
	if cfg.Logregex != nil && cfg.Logregex.LogFile != "" {
		logFile = cfg.Logregex.LogFile
	}
	s := newLogregexCountStrategy(logFile, "", "", "", false, cfg.Ready).(*logregexStrategy)
	return func() bool {
		sm, _ := s.Collect()
		return sm.ServerReady
	}
}
