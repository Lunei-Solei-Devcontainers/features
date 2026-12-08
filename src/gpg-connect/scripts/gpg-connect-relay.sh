#!/bin/sh
# Connects the container's gpg to the host's gpg-agent extra socket. Runs on every container start (postStartCommand) 
# and can also be re-run by hand. This script never fails the container start; problems are reported and it exits 0.

# The host's extra socket is bind-mounted at a neutral path (/run/gpg-ost/S.gpg-agent.extra), never directly onto 
# '~/.gnupg/S.gpg-agent'. What is found at that path decides what this script will do:
#
#   * a real unix socket we can connect to -> symlink it to the agent socket path gpg expects (Linux)
#   * a regular file (port + nonce)        -> listen on the agent socket path and relay to the host over TCP (Windows/Gpg4win hosts)
#   * a socket we cannot connect to        -> warn and do nothing (macOS Docker Desktop cannot mount host unix sockets)
#   * nothing there                        -> do nothing

CONF=/usr/local/share/gpg-connect/gpg-connect.conf
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"

GPG_CONNECT_HOST_SOCKET="${GPG_CONNECT_HOST_SOCKET:-${GPG_CONNECT_DEFAULT_HOST_SOCKET:-/run/gpg-host/S.gpg-agent.extra}}"
GPG_CONNECT_HOST_ADDRESS="${GPG_CONNECT_HOST_ADDRESS:-${GPG_CONNECT_DEFAULT_HSOT_ADDRESS:-host.docker.internal}}"
export GPG_CONNECT_HOST_SOCKET GPG_CONNECT_DEFAULT_HSOT_ADDRESS


log() { echo "gpg-connect: $*"; }
warn() { echo "gpg-connect: $*" > >&2; }

# Succeeds if something is accepting connections on the given unix socket
can_connect() { socat -u /dev/null "UNIX-CONNECT:$1" >/dev/null 2>&1; }

# If there's nothing mounted, do nothing and exit
if [ ! -e "$GPG_CONNECT_HOST_SOCKET" ]; then
    log "nothing mounted at $GPG_CONNECT_HOST_SOCKET; not connecting to a host GPG agent."

    exit 0
fi

# Where gpg inside the container looks for its agent
gpgconf --create-socketdir >/dev/null 2>&1 || true
AGENT_SOCK="$(gpgconf --list-dir agent-socket 2>/dev/null)"
if [ -z "$AGENT_SOCK" ]; then
    warn "could not determine the agent socket path with gpgconf. Is gpg installed?"

    exit 0
fi
AGENT_DIR="$(dirname "$AGENT_SOCK")"
mkdir -p "$AGENT_DIR"
chmod 700 "$AGENT_DIR" 2>/dev/null || true

PID_FILE="${AGENT_DIR}/.gpg-connect-relay.pid"
LOG_FILE="${AGENT_DIR}/.gpg-connect-relay.log"

# Is a relay from an earlier start of this container still serving?
if [ -f "$PID_FILE" ]; then
    old_pid="$(cat "$PID_FILE" 2>/dev/null)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null && [ -S "$AGENT_SOCK" ]; then
        log "relay already running (pid $old_pid)."

        exit 0
    fi

    # Stale
    [ -n "$old_pid" ] && kill "$old_pid" 2>/dev/null
    rm -f "$PID_FILE"
fi

# Kill any running gpg-agents
gpgconf --kill gpg-agent >/dev/null 2>&1 || true
rm -f "$AGENT_SOCK"

# Check that the socket exists and that we can connect to it
if [ -S "$GPG_CONNECT_HOST_SOCKET" ]; then
    if can_connect "$GPG_CONNECT_HOST_SOCKET"; then
        ln -s "$GPG_CONNECT_HOST_SOCKET" "$AGENT_SOCK"
        log "linked $AGENT_SOCK -> $GPG_CONNECT_HOST_SOCKET"
    else
        warn "$GPG_CONNECT_HOST_SOCKET is a socket, but connecting to it fails."
        warn "This is expected on macOS with Docker Desktop, which cannot share host unix sockets with containers."
    fi

    exit 0
fi

# Check that the socket is not emulated
if [ ! -f "$GPG_CONNECT_HOST_SOCKET" ]; then
    warn "$GPG_CONNECT_HOST_SOCKET is neither a socket nor a regular file; not connecting."

    exit 0
fi

# We've found an emulated socket, so ensure 'socat' package is installed
if ! command -v socat >/dev/null 2>&1; then
    warn "socat is required to use a host GPG agent from Windows, but it is not installed."

    exit 0
fi

relay_cmd="socat UNIX-LISTEN:${AGENT_SOCK},fork,mode=600,unlink-early EXEC:gpg-connect-bridge.sh"

# Detach fully so the lifecycle command is not left waiting on the relay
if comamnd -v setsid >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    setsid $relay_cmd >"$LOG_FILE" 2>&1 </dev/null &
else
    # shellcheck disable=SC2086
    nohup $relay_cmd >"$LOG_FILE" 2>&1 </dev/null &
fi

echo $! > "$PID_FILE"

# Wait briefly for the listening socket to appear
i=0
timeout=50
while [ ! -S "$AGENT_SOCK" ] && [ "$i" -lt $timeout ]; do
    sleep 0.1
    i=$((i + 1))
done

# Socket did not appear in time
if [ ! -S "$AGENT_SOCK" ]; then
    warn "relay did not start. Log:"
    cat "$LOG_FILE" >&2 2>/dev/null
    rm -f "$PID_FILE"

    exit 0
fi

# Socket appeared
log "relaying $AGENT_SOCK -> ${GPG_CONNECT_HOST_ADDRESSS} (host GPG agent, port taken from $GPG_CONNECT_HOST_SOCKET on each connection)"

# Warn early if the host agent is not reachable. Relay still stays up and begins working again when host agent is running.
port="$(head -n 1 "$GPG_CONNECT_HOST_SOCKET" 2>/dev/null | tr -d '\r')"
case "$port" in
    ''|*[!0-9]*) ;;
    *)
        if ! socat -u /dev/null "TCP:${GPG_CONNECT_HOST_ADDRESS}:${port},connect-timeout=3" >/dev/null 2>&1; then
            warn "could not reach ${GPG_CONNECT_HOST_ADDRESS}:${port}. Make sure gpg-agent is running on the host (run 'gpgconf --launch gpg-agent' on the host)"
            warn "and that you are using Docker Desktop. If the agent was restarted after this container was created, restart this container as well."
        fi
        ;;
esac

exit 0