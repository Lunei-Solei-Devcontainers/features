#!/bin/sh
set -e

is_root() {
    echo $([ "$(id -u)" -ne 0 ])
}