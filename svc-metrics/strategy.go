package main

import (
	"fmt"
	"os"
	"regexp"
	"strconv"
)

// Sample holds a single metrics reading from a strategy.
type Sample struct {
	ActivePlayerCount int
	PlayerNames       []string
	ServerReady       bool
}

// Strategy collects one Sample per call.
type Strategy interface {
	Collect() (Sample, error)
	// Name returns the strategy identifier for logging.
	Name() string
}

// newStrategy constructs the Strategy described by cfg.
func newStrategy(cfg *MetricsConfig) (Strategy, error) {
	switch cfg.Strategy {
	case "rcon":
		if cfg.RCON == nil {
			return nil, fmt.Errorf("strategy rcon requires rcon: block")
		}
		port, err := resolveIntEnv(cfg.RCON.PortEnv, cfg.RCON.defaultPort())
		if err != nil {
			return nil, fmt.Errorf("rcon port_env %q: %w", cfg.RCON.PortEnv, err)
		}
		password := cfg.RCON.PasswordPrefix + resolveStrEnv(cfg.RCON.PasswordEnv, cfg.RCON.Password)
		s := newRCONStrategy(port, password, cfg.RCON.Command, cfg.RCON.PlayersRegex, cfg.Ready).(*rconStrategy)
		if cfg.RCON.PasswordFile != "" {
			s.login = cfg.RCON.loginPassword
		}
		if cfg.RCON.CountRegex != "" {
			re, err := regexp.Compile(cfg.RCON.CountRegex)
			if err != nil {
				return nil, fmt.Errorf("rcon count_regex: %w", err)
			}
			s.countRegex = re
		}
		return s, nil

	case "a2s":
		if cfg.A2S == nil {
			return nil, fmt.Errorf("strategy a2s requires a2s: block")
		}
		defPort := cfg.A2S.Port
		if defPort == 0 {
			defPort = 27015
		}
		port, err := resolveIntEnv(cfg.A2S.QueryPortEnv, defPort)
		if err != nil {
			return nil, fmt.Errorf("a2s query_port_env %q: %w", cfg.A2S.QueryPortEnv, err)
		}
		switch cfg.A2S.Host {
		case "", "loopback", "container":
		default:
			return nil, fmt.Errorf("a2s host %q: want loopback or container", cfg.A2S.Host)
		}
		st := newA2SStrategy(port, cfg.Ready).(*a2sStrategy)
		st.host = cfg.A2S.Host
		st.excludeBots = cfg.A2S.ExcludeBots
		return st, nil

	case "logregex":
		if cfg.Logregex == nil {
			return nil, fmt.Errorf("strategy logregex requires logregex: block")
		}
		logFile := cfg.Logregex.LogFile
		if logFile == "" {
			logFile = "/var/log/gameserver/current"
		}
		return newLogregexCountStrategy(logFile, cfg.Logregex.JoinPattern, cfg.Logregex.LeavePattern, cfg.Logregex.CountPattern, cfg.Logregex.ReportNames, cfg.Ready), nil

	case "http":
		if cfg.HTTP == nil {
			return nil, fmt.Errorf("strategy http requires http: block")
		}
		if cfg.HTTP.PlayersField == "" {
			return nil, fmt.Errorf("strategy http requires http.players_field")
		}
		defPort := cfg.HTTP.Port
		if defPort == 0 {
			defPort = 8080
		}
		port, err := resolveIntEnv(cfg.HTTP.PortEnv, defPort)
		if err != nil {
			return nil, fmt.Errorf("http port_env %q: %w", cfg.HTTP.PortEnv, err)
		}
		return newHTTPStrategy(port, cfg.HTTP.Path, cfg.HTTP.PlayersField), nil

	default:
		return nil, fmt.Errorf("unknown strategy %q", cfg.Strategy)
	}
}

// resolveIntEnv reads an env var by name and converts it to int.
// Falls back to defaultVal when the var is empty or unset.
func resolveIntEnv(envVar string, defaultVal int) (int, error) {
	if envVar == "" {
		return defaultVal, nil
	}
	val := os.Getenv(envVar)
	if val == "" {
		return defaultVal, nil
	}
	n, err := strconv.Atoi(val)
	if err != nil {
		return 0, fmt.Errorf("parse %q=%q as int: %w", envVar, val, err)
	}
	return n, nil
}

// resolveStrEnv reads an env var by name. Falls back to defaultVal when empty.
func resolveStrEnv(envVar, defaultVal string) string {
	if envVar == "" {
		return defaultVal
	}
	val := os.Getenv(envVar)
	if val == "" {
		return defaultVal
	}
	return val
}
