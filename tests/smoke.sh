#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -r -- "$fixture"' EXIT
export DATA_DIR="$fixture/raw" F9P_DEV=/dev/null BAUD=38400
mkdir -p -- "$DATA_DIR/status"
recorded="$DATA_DIR/recorded.ubx"
printf 'UBX fixture\n' > "$recorded"

# Exercise two samples on the same day and keep the original dashboard schema.
printf '1.0\n' > "$fixture/.navpod_os_size"
bash "$repo/scripts/status.sh"
bash "$repo/scripts/status.sh"
awk -F, 'NF != 16 {exit 1} NR==1 && ($1!="timestamp" || $16!="connect_sessions"){exit 1}
         NR>1 && ($8!=1 || $9 !~ /^[0-9]+$/){exit 1} END {if (NR!=3) exit 1}' "$DATA_DIR"/status/status_*.csv

old_ubx="$DATA_DIR/old.ubx"
recent_ubx="$DATA_DIR/recent.ubx"
old_tmp="$DATA_DIR/old.ubx.tmp"
old_status="$DATA_DIR/status/status_20000101.csv"
touch -d '46 days ago' "$old_ubx"
touch -d '44 days ago' "$recent_ubx"
touch -t 200001010000 "$old_tmp" "$old_status" "$DATA_DIR/keep.txt"
bash "$repo/scripts/clean.sh"
[[ ! -e $old_ubx && ! -e $old_tmp && ! -e $old_status ]]
[[ -f $recorded && -f $recent_ubx && -f $DATA_DIR/keep.txt ]]
printf '16-column status CSV and retention checks passed.\n'
