package main

import (
	"fmt"
	"os"
	"strings"
)

// rconCLI runs `svc-metrics rcon <command...>`: one RCON command against the
// running game, using the port, password and prefix from its .bip-ops.yaml
// metrics.rcon block. Game scripts use it to save before a stop. Prints the
// reply and returns the process exit code.
func rconCLI(args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: svc-metrics rcon <command...>")
		return 2
	}
	gameserver := os.Getenv("BIPOPS_GAMESERVER")
	cfg, err := loadConfig("/gameservers/" + gameserver + "/.bip-ops.yaml")
	if err != nil {
		fmt.Fprintln(os.Stderr, "rcon: load config:", err)
		return 1
	}
	if cfg == nil || cfg.RCON == nil {
		fmt.Fprintln(os.Stderr, "rcon: no metrics.rcon block for", gameserver)
		return 1
	}
	port, err := resolveIntEnv(cfg.RCON.PortEnv, cfg.RCON.defaultPort())
	if err != nil {
		fmt.Fprintln(os.Stderr, "rcon:", err)
		return 1
	}
	password := cfg.RCON.PasswordPrefix + resolveStrEnv(cfg.RCON.PasswordEnv, cfg.RCON.Password)
	body, err := rconExec(port, password, strings.Join(args, " "))
	if err != nil {
		fmt.Fprintln(os.Stderr, "rcon:", err)
		return 1
	}
	fmt.Print(body)
	return 0
}
