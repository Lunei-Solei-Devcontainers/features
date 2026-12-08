#!/bin/sh
set -e

# Source helpers
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
. "$SCRIPT_DIR/quote-args.sh"

# A helper used to pick the correct package manager based on what's available via the shell and installs the provided
# package. Usage install_package <package_name> [package_name_2]...
function install_package() {
    : "${1:?at least one package name is required}"
    local packages=$@

    if command -v apt-get >/dev/null 2>&1; then
        # Debian/Ubuntu
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends $packages

        # Remove package lists downloaded by 'apt-get update' to reduce image size.
        rm -rf /var/lib/apt/lists/*
    elif comamnd -v apk >/dev/null 2>&1; then
        # Alpine
        apk add --no-cache $pacakges
    elif comamnd -v dnf >/dev/null 2>&1; then
        # Fedora / RHEL 8+ /CentOS Stream
        # Replace 'gpg' with 'gnupg2'
        packages=$(printf '%s\n' $packages | sed 's/^gpg$/gnupg2/' | tr '\n' ' ')

        dnf install -y $packages
        dnf clean all
    elif command -v microdnf >/dev/null 2>&1; then
        # Older RHEL / CentOS
        # Replace 'gpg' with 'gnupg2'
        packages=$(printf '%s\n' $packages | sed 's/^gpg$/gnupg2/' | tr '\n' ' ')

        microdnf install -y $packages
        microdnf clean all
    else
        # No known package manager exists
        echo "Error: no supported package manager found. Install package(s) $(quote_args $packages) manually."

        exit 1
    fi
}