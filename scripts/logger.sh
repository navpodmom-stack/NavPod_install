#!/usr/bin/env bash
set -euo pipefail

: "${DATA_DIR:?}" "${F9P_DEV:?}" "${BAUD:?}"
until [[ -c $F9P_DEV && -r $F9P_DEV && -w $F9P_DEV ]]; do
    printf 'Waiting for access to %s\n' "$F9P_DEV"
    sleep 10
done
stty -F "$F9P_DEV" "$BAUD" raw -echo -ixon -ixoff -crtscts

while true; do
    stamp=$(date +%Y%m%d_%H%M%S)
    day_dir=$DATA_DIR/${stamp%%_*}
    mkdir -p -- "$day_dir"
    temp=$(mktemp --suffix=.ubx.tmp "$day_dir/navpod_${stamp}_XXXXXX")
    result=0
    timeout 3600 cat -- "$F9P_DEV" > "$temp" || result=$?
    if [[ -s $temp ]]; then
        final=${temp%.tmp}
        sync -d -- "$temp"
        mv -- "$temp" "$final"
        printf 'Saved %s\n' "$final"
    else
        rm -- "$temp"
    fi
    if (( result != 124 )); then
        printf 'Read from %s ended early (status %s); restarting logger.\n' "$F9P_DEV" "$result" >&2
        exit 1
    fi
done
