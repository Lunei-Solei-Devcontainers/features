#!/bin/sh
set -e

function is_root() {
    echo $([ "$(id -u)" -ne 0 ])
}