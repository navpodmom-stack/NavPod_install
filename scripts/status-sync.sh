#!/usr/bin/env bash
set -euo pipefail
: "${DATA_DIR:?}" "${STATUS_TARGET:?}" "${STATION:?}" "${RSYNC_RSH:?}"

exec rsync -az --timeout=30 -- "$DATA_DIR/status/" "$STATUS_TARGET:navpod_direct/$STATION/status/"
