#!/bin/bash

# Windows/Gpg4win host: the "socket" is a file holding a port and a nonce. The relay listens on the agent socket path 
# and forwards to the TCP port, sending the nonce first.
case_relay_emulated_socket() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    printf "$NONCE_A" > "${WS}/../nonce"
    start_fake_tcp_agent "${WS}/../nonce" || fail_with "could not start fake agent" || exit 1
    write_host_socket_file "$HOST_SOCK" "$FAKE_PORT" "$NONCE_A"

    run_relay || fail_with "relay exited non-zero" || exit 1
    sock="$(ctr_agent_sock)"
    [ -S "$sock" ] || fail_with "no agent socket at $sock" || exit 1
    [ ! -L "$sock" ] || fail_with "agent socket should be a listening socket, not a symlink" || exit 1

    reply="$(ask_agent "$sock" "GETINFO version")"
    reply_is_healthy "$reply" || fail_with "unexpected reply: '$reply'" || exit 1
}

# The agent only answers if the nonce is right; a wrong one must not get through. This also proves the test above is 
# not passing vacuously.
case_relay_wrong_nonce_is_rejected() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    printf "$NONCE_A" > "${WS}/../nonce"
    start_fake_tcp_agent "${WS}/../nonce" || fail_with "could not start fake agent" || exit 1
    # The host file advertises a different nonce from the one the agent expects
    write_host_socket_file "$HOST_SOCK" "$FAKE_PORT" "$NONCE_B"

    run_relay || fail_with "relay exited non-zero" || exit 1
    reply="$(ask_agent "$(ctr_agent_sock)" "GETINFO version")"
    case "$reply" in
        *"bad nonce") ;;
        *) fail_with "expected the agent to reject the nonce, got: '$reply'" || exit 1 ;;
    esac
    reply_is_healthy "$reply" && { fail_with "a wrong nonce was accepted" || exit 1; }
    exit 0
}

# The host agent restarts (new port and nonce) while the container keeps running. The relay re-reads the file per 
# connection, so it keeps working.
case_relay_survives_host_agent_restart() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    printf "$NONCE_A" > "${WS}/../nonce"
    start_fake_tcp_agent "${WS}/../nonce" || fail_with "could not start fake agent" || exit 1
    write_host_socket_file "$HOST_SOCK" "$FAKE_PORT" "$NONCE_A"
    run_relay || fail_with "relay exited non-zero" || exit 1
    sock="$(ctr_agent_sock)"
    reply_is_healthy "$(ask_agent "$sock" "GETINFO version")" || fail_with "first conversation failed" || exit 1

    # Restart the host agent: new process, new prt, new nonce; the file is rewritten in place
    kill "$FAKE_PID" 2>/dev/null
    printf "$NONCE_B" > "${WS}/../nonce-b"
    start_fake_tcp_agent "${WS}/../nonce-b" || fail_with "could not start second fake agent" || exit 1
    write_host_socket_file "$HOST_SOCK" "$FAKE_PORT" "$NONCE_B"

    reply="$(ask_agent "$sock" "GETINFO version")"
    reply_is_healthy "$reply" || fail_with "relay did not pick up the new port/nonce: '$reply'" || exit 1
}

# Running the relay twice.
case_relay_is_idempotent() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    printf "$NONCE_A" > "${WS}/../nonce"
    start_fake_tcp_agent "${WS}/../nonce" || fail_with "could not start fake agent" || exit 1
    write_host_socket_file "$HOST_SOCK" "$FAKE_PORT" "$NONCE_A"

    run_relay || fail_with "first run non-zero" || exit 1
    pidfile="$(dirname "$(ctr_agent_sock)")/.gpg-connect-relay.pid"
    first_pid="$(cat "$pidfile")"

    run_relay || fail_with "second run exited non-zero" || exit 1
    grep -q "already running" "${WS}/../relay.log" || fail_with "second run did not report the relay as already running" || exit 1
    [ "$(cat "$pidfile")" = "$first_pid" ] || fail_with "second run replaced the running relay" || exit 1
    reply_is_healthy "$(ask_agent "$(ctr_agent_sock)" "GETINFO version")" || fail_with "relay stopped working after the second run" || exit 1
}

# A host file that is not a port + nonce that must be reported by the bridge, not hang, or crash the container start
case_relay_malformed_host_file() {
    new_sandbox
    trap stop_relay_and_fakes EXIT
    echo "this is not a port" > "$HOST_SOCK"

    run_relay || fail_with "relay must not fail the container start" || exit 1
    reply="$(ask_agent "$(ctr_agent_sock)" "GETINFO version")"
    reply_is_healthy "$reply" && { fail_with "got a healthy reply from a malformed host file" || exit 1; }
    sleep 0.3
    grep -q "does not start with a TCP port" "$(dirname "$(ctr_agent_sock)")/.gpg-connect-relay.log" \
        || fail_with "bridge did not report the malformed file" || exit 1
}