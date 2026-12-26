#!/bin/bash
# Usage: run-masked.sh VAR... -- command [args...]
#
# Runs a game server with stdout and stderr passed through mask-secrets, which
# replaces the value of each named env var (passwords, Steam tokens) with ***.
# Use it instead of `set -x` before a launch whose arguments hold a secret: it
# prints the launch command through the same filter, and it also masks a
# secret the server itself echoes (UE logs its full command line). It execs
# the command, so a backgrounded `run-masked.sh ... &` PID is the server's PID.
names=()
while [ $# -gt 0 ] && [ "$1" != "--" ]; do
  names+=("$1")
  shift
done
shift
exec > >(exec /gameservers/_shared/mask-secrets "${names[@]}") 2>&1
echo "+ $*"
exec "$@"
