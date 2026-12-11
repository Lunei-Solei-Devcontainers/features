#!/bin/bash

source dev-container-features-test-lib
source ./helpers.sh

# Source test scripts
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test-scripts"
for f in "$dir"/*.sh; do
    [ -r "$f" ] && source "$f"
done
unset f dir

ALICE_UID="Alice Test <alice@example.test>"
BOB_UID="Bob Test <bob@example.test>"
SCRATCH="$(mktemp -d)"
HOST_GNUPGHOME="${SCRATCH}/host-gnupg"
mkdir -p "$HOST_GNUPGHOME" && chmod 700 "$HOST_GNUPGHOME"

cleanup() {
    GNUPGHOME="$HOST_GNUPGHOME" gpgconf --kill all >/dev/null 2>&1 || true
    rm -rf "$SCRATCH"
}
trap cleanup EXIT

check "gpg is installed" gpg --version
check "gpg-agent is installed" command -v gpg-agent
check "git is available for tests" command -v git

IMPORT_SCRIPT="$(command -v import-gpg-keys.sh || true)"
check "import-gpg-keys.sh is on PATH (postCreateCommand calls it by name)" \
test -n "$IMPORT_SCRIPT"

check "socat is installed" command -v socat

RELAY_SCRIPT="$(command -v gpg-connect-relay.sh || true)"
check "gpg-connect-relay.sh is on PATH (postStartCommand calls it by name)" \
test -n "$RELAY_SCRIPT"
check "gpg-connect-bridge.sh is on PATH (the relay's socat executes it by name)" \
command -v gpg-connect-bridge.sh

ALICE_FPR="$(gen_key "$ALICE_UID")"
BOB_FPR="$(gen_key "$BOB_UID")"
check "test keys generated" \
test -n "$ALICE_FPR" -a -n "$BOB_FPR"

check "import: signing key chosen via git email" case_email_match
check "import: single exported key is used as fallback" case_single_key_fallback
check "import: ambiguous keys import, but do not enable signing" case_ambiguous_no_signing
check "import: partial email does not match a key" case_email_requires_whole_address
check "import: meta file without trailing newline" case_meta_without_trailing_newline
check "import: removes temp files afterwards" case_cleans_up
check "import: keys without meta are imported only" case_keys_without_meta
check "import: exits 0 when nothing was exported" case_no_export_files
check "import: exits non-zero on a corrupt key file" case_bad_key_file_fails

check "relay: emulated (Windows) socket is relayed over TCP with the nonce" case_relay_emulated_socket
check "relay: a wrong nonce is rejected by the agent" case_relay_wrong_nonce_is_rejected
check "relay: keeps working after the host agent restarts" case_relay_survives_host_agent_restart
check "relay: running it twice leaves one relay" case_relay_is_idempotent
check "relay: malformed host file is reported, start is not failed" case_relay_malformed_host_file
check "relay: real (Linux) socket is linked into place" case_relay_real_socket
check "relay: unconnectable socket (macOS) warns and changes nothing" case_relay_unconnectable_socket
check "relay: legacy mount on the agent socket path is left alone" case_relay_legacy_mount_left_alone
check "relay: nothing mounted is a quiet no-op" case_relay_nothing_mounted

reportResults