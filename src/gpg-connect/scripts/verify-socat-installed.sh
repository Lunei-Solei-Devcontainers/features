#!/bin/sh
set -e

# 'socat' provides the unix-socket listener and the TCP connection used to relay a host gpg-agent that cannot be 
# mounted as a real Unix socket (e.g. Gpg4win on Windows).

# Source helper scripts
HELPERS_DIR=$(cd "$(dirname "$0")/helpers" && pwd)
. "$HELPERS_DIR/is-root.sh"
. "$HELPERS_DIR/install-package.sh"


# Skip if already installed
if command -v socat >/dev/null 2>&1; then
    echo "socat already installed"

    exit 0
fi

# Package installation requires root. Theoretically, we're already root because this is called from 'install.sh', 
# so this is just a precaution.
if [ is_root -ne 0 ]; then
    echo "Error: must run as root to install packages" >&2

    exit 1
fi

# Install and verify
install_package socat
socat -V | sed -n '2p'