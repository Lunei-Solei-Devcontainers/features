#!/bin/sh
set -e

# Source helper scripts
HELPERS_DIR=$(cd "$(dirname "$0")/helpers" && pwd)
. "$HELPERS_DIR/is-root.sh"
. "$HELPERS_DIR/install-package.sh"

# Skip if already installed
if command -v gpg >/dev/null 2>&1; then
    echo "gpg already installed"

    exit 0
fi

# Package installation requires root. Theoretically, we're already root because this is called from 'install.sh', 
# so this is just a precaution.
if [ is_root -ne 0 ]; then
    echo "Error: must run as root to install packages"

    exit 1
fi

# Install and verify
install_package gpg
gpg --version | head -n1