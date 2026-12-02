#!/usr/bin/env bash
set -euo pipefail
: "${DATA_DIR:?}"

find "$DATA_DIR" -type f -name '*.ubx' -mmin +64800 -print -delete
find "$DATA_DIR" -type f -name '*.ubx.tmp' -mmin +4320 -print -delete
find "$DATA_DIR/status" -maxdepth 1 -type f -name 'status_*.csv' -mmin +21600 -print -delete
