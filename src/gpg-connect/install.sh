#!/bin/sh
set -e

SCRIPT_DIR=$(cd "$(dirname "$0")/scripts" && pwd)

# Verify GPG & socat are installed
"$SCRIPT_DIR/verify-gpg-installed.sh"
"$SCRIPT_DIR/verify-socat-installed.sh"

# Have remote user take ownership of ~/.gnupg
GNUPG_HOME="$_REMOTE_USER_HOME/.gnupg"
mkdir -p "$GNUPG_HOME"
chown "$_REMOTE_USER":"$(id -gn "$_REMOTE_USER")" "$GNUPG_HOME"
chmod 700 "$GNUPG_HOME"

# Debugging for ownership of ~/.gnupg
echo "Remote User:"
echo "    username = $_REMOTE_USER"
echo "    home = $_REMOTE_USER_HOME"
ls -ld "$_REMOTE_USER_HOME" "$_REMOTE_USER_HOME/.gnupg"
stat -c '%U:%G %u:%g %a %n' "$GNUPG_HOME"

# Feature options. Only accept characters not interpretable by a shell.
HOST_SOCKET_PATH="${HOSTSOCKETPATH:-/run/gpg-host/S.gpg-agent.extra}"
HOST_ADDRESS="${HOSTADDRESS:-host.docker.internal}"

case "$HOST_SOCKET_PATH" in
    /*[!A-Za-z0-9._/-]*|[!/]*)
        echo "Error: option 'hostSocketPath' must be an absolute path containing only letters, digits, '.', '_', '-', 
            and '/' (got '$HOST_SOCKET_PATH' instead)" >&2
        exit 1
    ;;
esac

case "$HOST_ADDRESS" in 
    ''|*[!A-Za-z0-9.:_-]*)
        echo "Error: option 'hostAddress' may only contain letters, digits, '.', ':', '_', and '-' (got '$HOST_ADDRESS' 
            instead)" >&2
        exit 1
        ;;
esac

# Write options to container. These are NOT temporary and should not be removed.
install -d -m 0755 /usr/local/share/gpg-connect
cat > /usr/local/share/gpg-connect/gpg-connect.conf <<EOF
# Auto written by gpg-connect devcontainer feature at build time
GPG_CONNECT_DEFAULT_HOST_SOCKET=${HOST_SOCKET_PATH}
GPG_CONNECT_DEFAULT_HOST_ADDRESS=${HOST_ADDRESS}
EOF
chmod 0644 /usr/local/share/gpg-connect/gpg-connect.conf

# Install scripts to somewhere on the PATH
install -m 0755 "$SCRIPT_DIR/import-gpg-keys.sh" /usr/local/bin/import-gpg-keys.sh
install -m 0755 "$SCRIPT_DIR/gpg-connect-relay.sh" /usr/local/bin/gpg-connect-relay.sh
install -m 0755 "$SCRIPT_DIR/gpg-connect-bridge.sh" /usr/local/bin/gpg-connect-bridge.sh