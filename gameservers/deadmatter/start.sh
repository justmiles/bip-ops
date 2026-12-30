#!/bin/bash
set -e

# Dead Matter dedicated server (Windows only, UE 5.2, run headless under
# distro Wine). Steam app 2584780 (anonymous SteamCMD, Windows platform); the
# game is app 2184150.
#   7777/udp  - game port (DEADMATTER_PORT, "-Port=")
#   27015/udp - Steam query port (DEADMATTER_QUERY_PORT, "-QueryPort="), A2S
# The server signs in to Steam as an anonymous game server and advertises both
# numbers as it sees them inside the container, so the platform publishes both
# ports with the same number inside and outside.
#
# Settings: Saved/Config/WindowsServer/Game.ini is rewritten from the
# environment at every start, and the world's saved session document (the
# game keeps ServerName and Password there too) is updated to the same values.
# See README for what each setting does and how it was checked.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=2184150
unset DISPLAY

GAME_EXE=DeadMatterServer-Win64-Shipping.exe
GAME_DIR=/game/DeadMatter/Binaries/Win64
GAME_BIN=$GAME_DIR/$GAME_EXE
SAVED=/game/DeadMatter/Saved
DOC_DIR="$SAVED/DM/Document"
CONFIG_DIR="$SAVED/Config/WindowsServer"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/DeadMatter.log"
STEAMWORKS=/game/.steamworks

# The install has a 420 KB launcher (DeadMatterServer.exe) in the root next to
# the 136 MB shipping exe; a cut download leaves the big one short or missing.
if [ ! -f "$GAME_BIN" ] || [ "$(stat -c %s "$GAME_BIN")" -lt 100000000 ]; then
  echo "ERROR: $GAME_BIN is missing or incomplete; the install did not complete" >&2
  exit 1
fi

# --- settings ---------------------------------------------------------------

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]{1,6}$ ]] || [ "$((10#$value))" -lt "$min" ] || [ "$((10#$value))" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$((10#$value))"
}

PORT="$(int_setting DEADMATTER_PORT 7777 1024 65535)"
QUERY_PORT="$(int_setting DEADMATTER_QUERY_PORT 27015 1024 65535)"
if [ "$PORT" = "$QUERY_PORT" ]; then
  echo "ERROR: DEADMATTER_PORT and DEADMATTER_QUERY_PORT are both $PORT; the game and the Steam query need their own ports" >&2
  exit 1
fi
# The platform passes 0 for "the size's maximum".
[ "${DEADMATTER_MAX_PLAYERS:-}" = 0 ] && DEADMATTER_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting DEADMATTER_MAX_PLAYERS 32 1 32)"

# Server name: letters, digits, spaces and - _ . ! ' ( ) [ ] # : + @ &, up to
# 64 characters. Anything else (control characters, quotes, '=', '?')
# becomes a space, so a name can never start a new line (another key) in
# Game.ini or break the command line.
DEFAULT_NAME="BipOps Dead Matter"
SERVER_NAME="$(printf '%s' "${DEADMATTER_SERVER_NAME:-$DEFAULT_NAME}" | tr -c "A-Za-z0-9 _.!'()#:+@&[]-" ' ' | tr -s ' ' | cut -c1-64 | sed 's/^ //; s/ *$//')"
[ -z "$SERVER_NAME" ] && SERVER_NAME="$DEFAULT_NAME"
if [ -n "${DEADMATTER_SERVER_NAME:-}" ] && [ "$SERVER_NAME" != "$DEADMATTER_SERVER_NAME" ]; then
  echo "WARNING: DEADMATTER_SERVER_NAME uses other characters than letters, digits, spaces and - _ . ! ' ( ) [ ] # : + @ & (or is over 64 characters); using '$SERVER_NAME'" >&2
fi

# Password: letters, digits and - _ . ! @ * + ~, up to 32 characters (a
# joining player sends it in the connect URL, "?Password=..."). Empty: no
# password. A value with other characters is refused (no password would be a
# surprise; a server that cannot start is not): the server starts without one
# and says so.
PASSWORD="${DEADMATTER_PASSWORD:-}"
if [ -n "$PASSWORD" ] && ! [[ "$PASSWORD" =~ ^[A-Za-z0-9._!@*+~-]{1,32}$ ]]; then
  echo "ERROR: DEADMATTER_PASSWORD may only use letters, digits and - _ . ! @ * + ~ (up to 32 characters); refusing to start without the password that was asked for" >&2
  exit 1
fi

mkdir -p "$CONFIG_DIR" "$LOG_DIR"
# Game.ini (CRLF, as UE writes it), rewritten at every start: a leftover file
# can never add a setting.
tmp="$(mktemp "$CONFIG_DIR/.game.XXXXXX")"
printf '[/Script/DeadMatter.DMGameSession]\r\nServerName=%s\r\nPassword=%s\r\n\r\n[/Script/Engine.GameSession]\r\nMaxPlayers=%s\r\n' \
  "$SERVER_NAME" "$PASSWORD" "$MAX_PLAYERS" >"$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$CONFIG_DIR/Game.ini"

# The world keeps its own copy of the session settings
# (DM/Document/<n>/Persistent/<map>/DMGameSession/<id>.json, a PropertyMap of
# Key/Value strings), loaded after Game.ini. Set ServerName and Password there
# too, so the values above are the ones in force (jq, no string pasting).
find "$DOC_DIR" -path '*/Persistent/*/DMGameSession/*.json' -type f 2>/dev/null | while IFS= read -r doc; do
  tmp="$(mktemp "$(dirname "$doc")/.session.XXXXXX")"
  if jq --arg name "$SERVER_NAME" --arg pw "$PASSWORD" '
      .SerializedOwner.PropertyMap |= map(
        if .Key == "ServerName" then .Value = $name
        elif .Key == "Password" then .Value = $pw
        else . end)' "$doc" >"$tmp" 2>/dev/null; then
    chmod 644 "$tmp"
    mv -f "$tmp" "$doc"
  else
    rm -f "$tmp"
    echo "WARNING: could not update the saved session settings in $doc" >&2
  fi
done

# --- Steam ------------------------------------------------------------------

# The server's Steam game server API needs the 64-bit Steam client files next
# to its exe; the install ships none. Without them it logs "Steam Dedicated
# Server API failed to initialize", binds no query port and is not listed.
# They come from Valve's own anonymous Steamworks SDK redist, app 1007.
echo "Updating the Steamworks redist (app 1007)..."
mkdir -p "$STEAMWORKS"
if ! HOME=/home/bipops /usr/lib/steamcmd/steamcmd.sh +@sSteamCmdForcePlatformType windows +force_install_dir "$STEAMWORKS" \
    +login anonymous +app_update 1007 +quit >/tmp/steamworks-update.log 2>&1; then
  echo "WARNING: the Steamworks redist update failed; using the files already there" >&2
  tail -n 5 /tmp/steamworks-update.log >&2 || true
fi
for dll in steamclient64.dll tier0_s64.dll vstdlib_s64.dll; do
  if [ -f "$STEAMWORKS/$dll" ]; then
    cmp -s "$STEAMWORKS/$dll" "$GAME_DIR/$dll" || cp -f "$STEAMWORKS/$dll" "$GAME_DIR/$dll"
  else
    echo "WARNING: $STEAMWORKS/$dll is missing: the server will not sign in to Steam or be listed" >&2
  fi
done

# --- Wine -------------------------------------------------------------------

if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it;
# run it with the noterm shim so only start.sh decides when Wine ends.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# --- stop -------------------------------------------------------------------

# Stop: the server does not save on exit (a console Ctrl+C ends it at once
# with no shutdown or save lines). It needs no save on exit either: the world
# is a folder of small JSON documents (Saved/DM/Document), one per object,
# each written when that object changes. A stop loses only a change made in
# the last moment. The hook ends Wine at once.
game_pid() { pgrep -u "$(id -u)" -f '^Z:.game.DeadMatter.Binaries.Win64.DeadMatterServer-Win64-Shipping\.exe' | head -1; }
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # does not save on exit, so kill Wine at once.
  pkill -KILL -u "$(id -u)" -f '[.]exe( |$)|[w]ineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}
stop_server() {
  # No set -e here: the stop also TERMs our own children, which must not abort.
  set +e
  echo "Stopping Dead Matter (pid $(game_pid)): no save on exit, every object was written when it last changed"
  cleanup
  sleep 0.5
  exit 0
}
trap stop_server TERM INT
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

ARGS=(DeadMatter -log "-Port=$PORT" "-QueryPort=$QUERY_PORT" "-SteamServerName=$SERVER_NAME")

# a2s_answers: 0 when the server answers a Steam A2S_INFO query on its query
# port (on 127.0.0.1 or the container's own address), with the challenge
# round trip Steam uses.
a2s_answers() {
  perl -MIO::Socket::INET -e '
    my ($port, @hosts) = @ARGV;
    my $q = "\xff\xff\xff\xffTSource Engine Query\0";
    for my $host (@hosts) {
      my $s = IO::Socket::INET->new(Proto => "udp", PeerAddr => $host, PeerPort => $port) or next;
      my $req = $q;
      for (1 .. 2) {
        $s->send($req);
        my $rin = ""; vec($rin, fileno($s), 1) = 1;
        last unless select(my $rout = $rin, undef, undef, 2);
        my $d; $s->recv($d, 65535);
        last if length($d) < 5;
        my $type = substr($d, 4, 1);
        exit 0 if $type eq "I";
        last unless $type eq "A";
        $req = $q . substr($d, 5, 4);
      }
    }
    exit 1;' "$QUERY_PORT" 127.0.0.1 $(hostname -i 2>/dev/null | awk '{print $1}')
}

# launch: start the game once and follow its log.
launch() {
  # UE renames the last log (~30 MB per boot) to DeadMatter-backup-<time>.log at
  # each start; keep three.
  ls -1t "$LOG_DIR"/DeadMatter-backup-*.log 2>/dev/null | tail -n +4 | while read -r old; do rm -f "$old"; done
  # Each start also leaves a Saved/Config/CrashReportClient/UECC-* folder; keep three.
  ls -1dt "$SAVED"/Config/CrashReportClient/UECC-* 2>/dev/null | tail -n +4 | while read -r old; do rm -rf "$old"; done
  touch "$LOG_DIR/.launch"

  local world_state="new world"
  compgen -G "$DOC_DIR/*/Persistent/*/DMGameSession/*.json" >/dev/null && world_state="saved world (Saved/DM)"
  echo "Starting Dead Matter: name '$SERVER_NAME', $world_state, port $PORT/udp, query port $QUERY_PORT/udp, max players $MAX_PLAYERS, password $([ -n "$PASSWORD" ] && echo set || echo none). The map takes 10-15 minutes to load."

  # stdout only repeats the log file (plus Steam's assertion noise); the log
  # file goes to this script's output (s6-log, Loki, svc-metrics).
  cd "$GAME_DIR"
  term_blocked wine "$GAME_BIN" "${ARGS[@]}" >/dev/null 2>&1 &
  SERVER_PID=$!
  cd /game

  # Log filter:
  # - CRs stripped.
  # - The password masked: a joining player's connect URL ("LogNet: Login
  #   request: ...?Password=...") carries the password they typed, right or
  #   wrong, and the value itself wherever else it shows up.
  # - Dropped: per-object lines a boot repeats ~150,000 times (actor
  #   registration, saved documents loaded, loot containers without a loot
  #   table, divide-by-zero script warnings, physics mesh warnings, packages
  #   the server build leaves out).
  (
    trap '' TERM INT HUP
    # Wait for this run's log file: the server moves the old one aside first.
    for _ in $(seq 1 240); do
      [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.5
    done
    exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
  ) | (
    trap '' TERM INT HUP
    exec sed -u -E -e 's/\r$//' \
      -e 's/([?&]Password=)[^?&[:space:]]*/\1***/Ig' \
      -e '/USpatialReplicationRelevancy::RegisterSpatialActor/d' \
      -e '/LogDocumentSubsystem: Display: Loaded file/d' \
      -e '/LogDMInventory: Error: UInventoryManagerComponent_Base::GetInventory - Index is out of range/d' \
      -e '/ALootContainer::(RefreshLootContainerContents|BeginPlay)/d' \
      -e '/LogDMLoot: Warning: Failed to refresh loot container/d' \
      -e '/Script Msg: Divide by zero/d' \
      -e '/LogPhysics: Warning: TConvex Name/d' \
      -e '/LogStreaming: Warning: (LoadPackage|ImportPackages): SkipPackage/d' \
      -e '/LogUObjectGlobals: Warning: Failed to find object/d'
  ) | DEADMATTER_PASSWORD="$PASSWORD" /gameservers/_shared/mask-secrets DEADMATTER_PASSWORD &
}

# this_log_has <regex>: this launch's log file has a matching line.
this_log_has() { [ "$LOG" -nt "$LOG_DIR/.launch" ] && grep -qE "$1" "$LOG" 2>/dev/null; }

# Steam registration: the game signs in to Steam only once the map is loaded
# and gives the session 15 s ("FOnlineAsyncTaskSteamCreateServer
# bWasSuccessful: 0 ... failed in 15.0 seconds"). When the sign-in is slower
# (seen on a first boot whose new world was still being written), the session
# is never created: the game's own retries fail the same way, A2S never
# answers and the server is not listed. The watchdog relaunches the game then
# (a relaunch boots the saved world; its sign-in took ~2 s). Ready is printed
# only once the world is loaded (a RegisterServer line with a non-zero log
# frame number) and A2S answers.
RELAUNCHES=0
MAX_RELAUNCHES=2
GAVE_UP=""
while :; do
  launch
  READY=""
  RELAUNCH=""
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    if [ -z "$READY" ] && this_log_has '\]\[ *[1-9][0-9]*\]LogDMDebug: \[ADMGameSession::RegisterServer' && a2s_answers; then
      READY=1
      echo "Dead Matter is ready: listed on Steam as '$SERVER_NAME' (A2S answers on query port $QUERY_PORT)"
    fi
    if [ -z "$READY" ] && this_log_has 'FOnlineAsyncTaskSteamCreateServer bWasSuccessful: 0'; then
      if [ "$RELAUNCHES" -lt "$MAX_RELAUNCHES" ]; then
        RELAUNCHES=$((RELAUNCHES + 1))
        echo "WARNING: the server could not create its Steam session (the Steam sign-in took longer than the game waits), so it would not be listed; relaunching the game ($RELAUNCHES of $MAX_RELAUNCHES)" >&2
        RELAUNCH=1
        cleanup
        break
      fi
      [ -z "$GAVE_UP" ] && echo "WARNING: the Steam session failed again after $MAX_RELAUNCHES relaunches; the server keeps running but may not be listed until it is restarted" >&2
      GAVE_UP=1
    fi
    sleep 10 &
    wait $! 2>/dev/null || true
  done
  set +e
  wait "$SERVER_PID"
  RC=$?
  set -e
  cleanup
  sleep 1
  [ -n "$RELAUNCH" ] || break
  # Relaunch: the noterm wineserver went with the cleanup.
  LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p
done
echo "Dead Matter exited with code $RC"
exit "$RC"
