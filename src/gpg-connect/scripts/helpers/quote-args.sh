#!/bin/sh
set -e

quote_args() {
    out=
    for arg in "$@"; do
        esc=$(printf '%s' "$arg" | sed "s/'/'\\\\''/g")
        out="${out:+$out }'$esc'"
    done
    printf '%s\n' "$out"
}