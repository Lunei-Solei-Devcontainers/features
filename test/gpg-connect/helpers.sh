#!/bin/bash

# Helpers

# gen_key <uid>
# Prints the new key's primary fingerprint.
gen_key() {
    GNUPGHOME="$HOST_GNUPGHOME" gpg --batch --quiet --passphrase '' \
        --quick-generate-key "$1" ed25519 sign never >/dev/null 2>&1 || return 1
    GNUPGHOME="$HOST_GNUPGHOME" gpg --list-keys --with-colons "$1" \
        | awk -F: '$1 == "fpr" { print $10; exit }'
}

# stage_export <workspace> <fpr> <uid> [<fpr> <uid> ...]
# Writes <workspace>/tmp/.gpg-export.{gpg, meta} like the export script does.
stage_export() {
    local ws="$1"; shift
    local fprs="" meta=""
    mkdir -p "${ws}/tmp"
    while [ "$#" -ge 2 ]; do
        fprs="${fprs} $1"
        meta="${meta}$(printf '%s\t%s\n' "$1" "$2")"$'\n'
        shift 2
    done

    GNUPGHOME="$HOST_GNUPGHOME" gpg --export $fprs > "${ws}/tmp/.gpg-export.gpg"
    printf '%s' "$meta" > "${ws}/tmp/.gpg-export.meta"
}

# new_sandbox
# Sets WS, HOME_DIR, CTR_GNUPGHOME for the calling subshell.
new_sandbox() {
    local d
    d="$(mktemp -d "${SCRATCH}/case.XXXXXX")"
    WS="${d}/workspace"
    HOME_DIR="${d}/home"
    CTR_GNUPGHOME="${d}/ctr-gnupg"
    mkdir -p "$WS" "$HOME_DIR" "$CTR_GNUPGHOME"
    chmod 700 "$CTR_GNUPGHOME"
    # Where a test puts the 'mounted host socket' and the background processes (fake agents) it must stop afterwards
    HOST_SOCK="${d}/host-socket"
    BG_PIDS=""
}

# run_import
# Run the feature's postCreateCommand from the workspace directory in an isolated HOME/GNUPGHOME.
run_import() {
    ( cd "$WS" && HOME="$HOME_DIR" GNUPGHOME="$CTR_GNUPGHOME" sh "$IMPORT_SCRIPT" ) \
        >"${WS}/../import.log" 2>&1
}

git_cfg() {
    HOME="$HOME_DIR" git config --global --get "$1" 2>/dev/null || true
}

ctr_has_key() {
    GNUPGHOME="$CTR_GNUPGHOME" gpg --list-keys --with-colons "$1" 2>/dev/null | grep -q "^fpr:::::::::$1:"
}

fail_with() {
    echo "    ASSERT FAILED: $*" >&2
    [ -f "${WS:-/nonexistent}/../import.log" ] && sed 's/^/ | /' "${WS}/../import.log" >&2
    return 1
}

# Relay Helpers

# 16-byte nonces (printf format strings) holding bytes that break naive handling: newlines, NUL, CR and a high byte.
NONCE_A='\n\000\377\r\nabcdefghijk'
NONCE_B='lmnopqrstuvwxyz\n\n'

# Writes a stand-in for the gpg-agent's Aussuan server. Given a nonce file it first requires those 16 bytes, like 
# libassuan's emulated sockets do, and answers 'ERR' if they are wrong. Then it greets, echoes each command as 
# 'OK <command>', and closes on BYE.
ensure_fake_agent_script() {
    FAKE_AGENT_SESSION="${SCRATCH}/fake-agent-session.sh"
    [ -x "$FAKE_AGENT_SESSION" ] && return 0
    cat > "$FAKE_AGENT_SESSION" <<'EOF'
#!/bin/sh
if [ -n "$1" ]; then
    got="$(mktemp)"
    dd bs=1 count=16 of="$got" 2>/dev/null
    if ! cmp -s "$got" "$1"; then
        rm -f "$got"
        echo "ERR 1 bad nonce"
        exit 0
    fi
    rm -f "$got"
fi
echo "OK Pleased to meet you"
while read -r line; do
    case "$line" in
        BYE*) echo "OK closing connection"; exit 0 ;;
        *) echo "OK $line" ;;
    esac
done
EOF
    chmod +x "$FAKE_AGENT_SESSION"
}

# start_fake_tcp_agent <nonce-file>
# Fake Windows-style agent: listens on a free loopback port (sets FAKE_PORT) and demands the nonce in <nonce-file>.
start_fake_tcp_agent() {
    ensure_fake_agent_script
    local tries=0 port pid
    while [ "$tries" -lt 20 ]; do
        port=$((20000 + RANDOM % 30000))
        socat "TCP-LISTEN:${port},bind=127.0.0.1,reuseaddr,fork" "EXEC:${FAKE_AGENT_SESSION} $1" >/dev/null 2>&1 &
        pid=$!
        sleep 0.2
        if kill -0 "$pid" 2>/dev/null; then
            FAKE_PORT="$port"
            FAKE_PID="$pid"
            BG_PIDS="${BG_PIDS} ${pid}"
            return 0
        fi
        tries=$((tries + 1))
    done
    return 1
}

# start_fake_unix_agent <socket-path>
# Fake Linux-style agent on a real unix socket (no nonce).
start_fake_unix_agent() {
    ensure_fake_agent_script
    local i=0
    mkdir -p "$(dirname "$1")"
    socat "UNIX-LISTEN:$1,fork,mode=600" "EXEC:${FAKE_AGENT_SESSION}" >/dev/null 2>&1 &
    FAKE_PID=$!
    BG_PIDS="${BG_PIDS} ${FAKE_PID}"
    while [ ! -S "$1" ] && [ "$i" -lt 50 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    [ -S "$1" ]
}

# write_host_socket_file <file> <port> <nonce-printf-format>
# Writes what Gpg4win's gpg-agent writes for an emulated socket: the port, a newline, then 16 raw nonce bytes.
write_host_socket_file() {
    {
        printf '%s\n' "$2"
        # shellcheck disable=SC2059
        printf "$3"
    } > "$1"
}

# The socket path gpg in the sandbox expects its agent at
ctr_agent_sock() {
    HOME="$HOME_DIR" GNUPGHOME="$CTR_GNUPGHOME" gpgconf --list-dir agent-socket
}

# run_relay
# Run the feature's postStartCommand from the workspace in an isolated HOME/GNUPGHOME, pointed at $HOST_SOCK and 
# reaching the "host" on loopback.
run_relay() {
    ( cd "$WS" && HOME="$HOME_DIR" GNUPGHOME="$CTR_GNUPGHOME" \
        GPG_CONNECT_HOST_SOCKET="$HOST_SOCK" GPG_CONNECT_HOST_ADDRESS="127.0.0.1" sh "$RELAY_SCRIPT" \
        >"${WS}/../relay.log" 2>&1 )
}

# ask_agent <socket> <command>
# Sends the commands, then BYE, down a unix socket and prints everything that comes back.
ask_agent() {
    local sock="$1"
    shift
    printf '%s\n' "$@" BYE | socat -t 5 - "UNIX-CONNECT:${sock}" 2/dev/null
}

# Stops the relay started by run_relay and any fake agents. Use as: trap stop_relay_and_fakes EXIT
stop_relay_and_fakes() {
    local sock pidfile pid
    sock="$(ctr_agent_sock 2>/dev/null)"
    if [ -n "$sock" ]; then
        pidfile="$(dirname "$sock")/.gpg-connect-relay.pid"
        [ -f "$pidfile" ] && kill "$(cat "$pidfile")" 2>/dev/null
    fi
    for pid in ${BG_PIDS:-}; do
        kill "$pid" 2>/dev/null
    done
    return 0
}

# reply_is_healthy <reply>
# True if the reply has the fake agent's greeting, the echoed command, and the goodbye, in that order.
reply_is_healthy() {
    case "$1" in
        *"OK Pleased to meet you"*"OK GETINFO version"*"OK closing connection"*) return 0 ;;
        *) return 1 ;;
    esac
}