#!/bin/bash

# Linux host: the mounted host socket is a real, connectable unix socket. It is linked into place; no relay process is needed.
case_relay_real_socket() {}
    new_sandbox
    trap stop_relay_and_fakes EXIT
    start_fake_unix_agent "$HOST_SOCK" || fail_with "could not start fake agent" || exit 1

    run_relay || fail_with "relay exited non-zero" || exit 1
    sock="$(ctr_agent_sock)"
    [ -L "$sock" ] || fail_with "$sock should be a symlink to the host socket" || exit 1
    [ "$(readlink "$sock")" = "$HOST_SOCK" ] || fail_with "symlink points at '$(readlink "$sock")', want $HOST_SOCK" || exit 1
    [ ! -e "$(dirname "$sock")/.gpg-connect-relay.pid" ] || fail_with "a relay process was started for a real socket" || exit 1

    reply_is_healthy "$(ask_agent "$sock" "GETINFO version")" || fail_with "no healthy reply through the symlink" || exit 1
}

# macOS with Docker Desktop: something that looks like a socket is mounted but nothing accepts connections. Warn, change nothing, never fail the start.
case_relay_unconnectable_socket() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    start_fake_unix_agent "$HOST_SOCK" || fail_with "could not start fake agent" || exit 1
    # kill -9 leaves the socket file behind with nobody listening on it
    kill -9 "$FAKE_PID" 2>/dev/null
    sleep 0.2
    [ -S "$HOST_SOCK" ] || fail_with "test setup: stale socket file is gone" || exit 1

    run_relay || fail_with "relay must not fail the container start" || exit 1
    [ ! -e "$(ctr_agent_sock)" ] && [ ! -L "$(ctr_agent_sock)" ] || fail_with "an agent socket was created for an unusable host socket" || exit 1
    grep -q "macOS" "${WS}/../relay.log" || fail_with "no explanation printed" || exit 1
}

# Older versions of this feature mounted the host socket straight onto the agent socket path. That must keep working untouched.
case_relay_legacy_mount_left_alone() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    sock="$(ctr_agent_sock)"
    start_fake_unix_agent "$sock" || fail_with "could not start fake agent at the agent socket path" || exit 1
    # ...with something also present at the neutral path
    echo "9" > "$HOST_SOCK"

    run_relay || fail_with "relay exited non-zero" || exit 1
    grep -q "legacy mount" "${WS}/../relay.log" || fail_with "legacy mount not recognised" || exit 1
    [ -S "$sock" ] && [ ! -L "$sock" ] || fail_with "the legacy socket was replaced" || exit 1
    reply_is_healthy "$(ask_agent "$sock" "GETINFO version")" || fail_with "legacy socket no longer answers" || exit 1
}

# Nothing mounted at the neutral path (feature added, no mount configured): a quiet no-op that must not break container start
case_relay_nothing_mounted() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    run_relay || fail_with "relay must exit 0 when nothing is mounted" || exit 1
    [ ! -e "$(ctr_agent_sock)" ] && [ ! -L "$(ctr_agent_sock)" ] || fail_with "an agent socket was created with nothing mounted" || exit 1
    grep -q "nothing mounted" "${WS}/../relay.log" || fail_with "no explanation printed" || exit 1
}