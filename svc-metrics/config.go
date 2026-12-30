package main

import (
	"fmt"
	"os"
	"strings"
	"time"

	"gopkg.in/yaml.v3"
)

// BipOpsYAML is the top-level .bip-ops.yaml structure (only fields we need).
type BipOpsYAML struct {
	Metrics   *MetricsConfig `yaml:"metrics"`
	BackupDir string         `yaml:"backupdir"`
}

// loadBackupDir returns the game's backupdir, or "" if unreadable.
func loadBackupDir(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	var top BipOpsYAML
	if yaml.Unmarshal(data, &top) != nil {
		return ""
	}
	return top.BackupDir
}

// MetricsConfig is the metrics: block in .bip-ops.yaml.
type MetricsConfig struct {
	Strategy string          `yaml:"strategy"`
	Interval string          `yaml:"interval"`
	RCON     *RCONConfig     `yaml:"rcon"`
	A2S      *A2SConfig      `yaml:"a2s"`
	Logregex *LogregexConfig `yaml:"logregex"`
	HTTP     *HTTPConfig     `yaml:"http"`
	Ready    *ReadyConfig    `yaml:"ready"`
}

// HTTPConfig holds the http: sub-block: a local HTTP endpoint that returns a
// JSON object with a numeric player count field.
type HTTPConfig struct {
	PortEnv      string `yaml:"port_env"`
	Port         int    `yaml:"port"`
	Path         string `yaml:"path"`
	PlayersField string `yaml:"players_field"`
}

// RCONConfig holds the rcon: sub-block.
type RCONConfig struct {
	Command      string `yaml:"command"`
	PlayersRegex string `yaml:"players_regex"`
	PortEnv      string `yaml:"port_env"`
	// Port is the fallback when port_env is unset or empty (default 25575).
	Port        int    `yaml:"port"`
	PasswordEnv string `yaml:"password_env"`
	// Password is the fallback when password_env is unset or empty.
	Password string `yaml:"password"`
	// PasswordPrefix is prepended to the password at login (Frozen Flame wants "admin:<password>").
	PasswordPrefix string `yaml:"password_prefix"`
	// PasswordFile, when set and non-empty, is read on every login and wins over
	// password_env. A game script writes a per-launch secret there (Squad), since
	// svc-metrics does not inherit the environment of start.sh.
	PasswordFile string `yaml:"password_file"`
	// CountRegex, when set, reads the player count from its first capture group
	// (e.g. "(\d+) players online") instead of counting players_regex matches.
	CountRegex string `yaml:"count_regex"`
}

// A2SConfig holds the a2s: sub-block.
type A2SConfig struct {
	QueryPortEnv string `yaml:"query_port_env"`
	// Port is the fallback when query_port_env is unset or empty (default 27015).
	Port int `yaml:"port"`
	// Host picks the address queried: "" (default) tries 127.0.0.1 and then the
	// container's own IPv4 (srcds ignores A2S sent from 127.0.0.1), "loopback"
	// only 127.0.0.1, "container" only the container's IPv4 (Left 4 Dead binds
	// 0.0.0.0 but never answers A2S sent from 127.0.0.1).
	Host string `yaml:"host"`
	// ExcludeBots subtracts the bot count of the A2S_INFO reply from its player
	// count (Condition Zero lists its official bots as players, so a server with
	// only bots would never stop when idle).
	ExcludeBots bool `yaml:"exclude_bots"`
}

// LogregexConfig holds the logregex: sub-block.
type LogregexConfig struct {
	JoinPattern  string `yaml:"join_pattern"`
	LeavePattern string `yaml:"leave_pattern"`
	// ReportNames surfaces the join/leave capture group as the player name in the UI.
	// Opt-in: only set it when the capture is a display name, never a Steam ID or
	// other internal identifier (default false = count only).
	ReportNames bool   `yaml:"report_names"`
	LogFile     string `yaml:"log_file"`
	// CountPattern, when set, takes the player count from the first capture group
	// of the latest matching line (e.g. CryoFall's "players_online_count: 0 (1)").
	// It overrides the join/leave tally; join/leave patterns become optional.
	CountPattern string `yaml:"count_pattern"`
}

// ReadyConfig holds the ready: sub-block.
type ReadyConfig struct {
	LogPattern string `yaml:"log_pattern"`
	// Timeout (a Go duration, e.g. "25m") replaces the 10-minute probeTimeout:
	// how long after launch a game whose probe or ready line has not been seen
	// is reported ready anyway. For games whose normal boot takes longer than
	// 10 minutes (Dead Matter loads its whole map).
	Timeout string `yaml:"timeout"`
}

// loadConfig parses the .bip-ops.yaml at path and returns its metrics block.
// Returns nil metrics if the file has no metrics: block (strategy: none).
func loadConfig(path string) (*MetricsConfig, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", path, err)
	}
	var top BipOpsYAML
	if err := yaml.Unmarshal(data, &top); err != nil {
		return nil, fmt.Errorf("parse %s: %w", path, err)
	}
	return top.Metrics, nil
}

// parseDuration parses a duration string, returning defaultDur on error.
func parseDuration(s string, defaultDur time.Duration) time.Duration {
	if s == "" {
		return defaultDur
	}
	d, err := time.ParseDuration(s)
	if err != nil {
		return defaultDur
	}
	return d
}

// defaultPort is the RCON port used when port_env is unset or empty.
func (c *RCONConfig) defaultPort() int {
	if c.Port > 0 {
		return c.Port
	}
	return 25575
}

// loginPassword is the RCON login: password_prefix plus the password_file
// contents when that file exists and is non-empty, else password_env, else
// password.
func (c *RCONConfig) loginPassword() string {
	if c.PasswordFile != "" {
		if b, err := os.ReadFile(c.PasswordFile); err == nil {
			if pw := strings.TrimSpace(string(b)); pw != "" {
				return c.PasswordPrefix + pw
			}
		}
	}
	return c.PasswordPrefix + resolveStrEnv(c.PasswordEnv, c.Password)
}
