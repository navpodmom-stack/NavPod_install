#!/usr/bin/env bash
set -eu
: "${DATA_DIR:?}" "${F9P_DEV:?}"
export LC_ALL=C

status_dir=$DATA_DIR/status
mkdir -p -- "$status_dir"
timestamp=$(date '+%Y-%m-%dT%H:%M:%S')

cpu_temp=$(vcgencmd measure_temp 2>/dev/null | grep -oE '[0-9.]+' | head -1)
throttled=$(vcgencmd get_throttled 2>/dev/null | cut -d= -f2)
disk_pct=$(df --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9')
mem_pct=$(free 2>/dev/null | awk '/^Mem:/ && $2 > 0 {printf "%.0f", $3/$2*100}')
load1=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || true)
uptime_hr=$(awk '{printf "%.1f", $1/3600}' /proc/uptime 2>/dev/null || true)
logger_state=$(systemctl is-active navpod-uart-logger.service 2>/dev/null || true)
f9p=0
if [[ -c $F9P_DEV ]]; then f9p=1; fi

age_min=NA
size_kb=NA
latest=$(find "$DATA_DIR" -type f -name '*.ubx' -printf '%T@ %p\n' | sort -nr | head -1)
if [[ -n $latest ]]; then
    latest_path=${latest#* }
    if metadata=$(stat -c '%Y %s' -- "$latest_path" 2>/dev/null); then
        read -r modified bytes <<< "$metadata"
        age_min=$(( ($(date +%s) - modified) / 60 ))
        size_kb=$(( bytes / 1024 ))
    fi
fi

connect_sessions=NA
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
if command -v rpi-connect >/dev/null && connect_status=$(LC_ALL=C rpi-connect status 2>/dev/null); then
    connect_sessions=$(grep -oE '[0-9]+ session' <<< "$connect_status" | awk '{s+=$1} END{print s+0}')
fi

read -r disk_used_gb disk_total_gb < <(
    df -BM --output=used,size / 2>/dev/null |
        awk 'NR==2 {printf "%.1f %.1f\n", $1/1024, $2/1024} END {if (NR<2) print "NA NA"}'
)
disk_data_gb=$(du -smx -- "$DATA_DIR" 2>/dev/null | awk '{printf "%.1f", $1/1024}')
os_cache="$(dirname -- "$DATA_DIR")/.navpod_os_size"
cache_mtime=$(stat -c %Y -- "$os_cache" 2>/dev/null || printf '0')
if [[ ! -s $os_cache ]] || (( $(date +%s) - cache_mtime >= 86400 )); then
    du -smx /usr /var /boot /etc /opt 2>/dev/null |
        awk '{s+=$1} END{if (NR) printf "%.1f\n", s/1024; else print "NA"}' > "$os_cache.tmp"
    mv -- "$os_cache.tmp" "$os_cache"
fi
disk_os_gb=$(cat -- "$os_cache")

csv="$status_dir/status_${timestamp:0:4}${timestamp:5:2}${timestamp:8:2}.csv"
header='timestamp,cpu_temp_c,throttled,disk_use_pct,mem_use_pct,load_1min,logger_active,f9p_present,latest_ubx_age_min,latest_ubx_size_kb,uptime_hr,disk_used_gb,disk_total_gb,disk_data_gb,disk_os_gb,connect_sessions'
if [[ ! -s $csv ]]; then printf '%s\n' "$header" > "$csv"; fi
(
    IFS=,
    record=("$timestamp" "${cpu_temp:-NA}" "${throttled:-NA}" "${disk_pct:-NA}"
        "${mem_pct:-NA}" "${load1:-NA}" "${logger_state:-unknown}" "$f9p" "$age_min"
        "$size_kb" "${uptime_hr:-NA}" "$disk_used_gb" "$disk_total_gb"
        "${disk_data_gb:-NA}" "${disk_os_gb:-NA}" "$connect_sessions")
    printf '%s\n' "${record[*]}" >> "$csv"
)
