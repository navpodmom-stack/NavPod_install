#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: sudo bash install.sh [--user USER] [--device /dev/PATH] [--baud RATE] [--data-dir PATH]
                            [--syncthing] [--station NAME --status-target USER@HOST]
EOF
}

fail() { printf '%s\n' "$*" >&2; exit 1; }

run_user=${SUDO_USER:-}
device=/dev/ttyACM0
baud=38400
data_dir=
syncthing=false
station=
status_target=
while (( $# )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --syncthing) syncthing=true; shift ;;
        --user|--device|--baud|--data-dir|--station|--status-target)
            (( $# >= 2 )) && [[ $2 != --* && -n $2 ]] || fail "Missing value for $1"
            case "$1" in
                --user) run_user=$2 ;;
                --device) device=$2 ;;
                --baud) baud=$2 ;;
                --data-dir) data_dir=$2 ;;
                --station) station=$2 ;;
                --status-target) status_target=$2 ;;
            esac
            shift 2 ;;
        *) fail "Unknown argument: $1 (see --help)" ;;
    esac
done

[[ $EUID == 0 ]] || fail 'Run with sudo.'
[[ $(uname -s) == Linux && -d /run/systemd/system ]] || fail 'Requires Linux with systemd running.'
[[ $run_user =~ ^[a-z_][a-z0-9_-]*$ && $run_user != root ]] || fail 'Specify an existing non-root user with --user.'
passwd_entry=$(getent passwd "$run_user") || fail "No such user: $run_user"
IFS=: read -r _ _ run_uid _ _ run_home _ <<< "$passwd_entry"
[[ $run_uid != 0 && $run_home =~ ^/home/[a-zA-Z0-9_-][a-zA-Z0-9._/-]*$ && -d $run_home ]] || fail 'User must have an existing home directory under /home.'
[[ $device =~ ^/dev/[a-zA-Z0-9._:+/-]+$ ]] || fail 'Device must be a path under /dev.'
[[ $baud =~ ^[1-9][0-9]*$ ]] || fail 'Baud rate must be a positive integer.'
if [[ -n $station || -n $status_target ]]; then
    [[ $station =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || fail 'Supply --station with letters, digits, underscores or hyphens.'
    [[ $status_target =~ ^[a-z_][a-z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || fail 'Supply --status-target as user@host.'
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
data_dir=${data_dir:-$run_home/navpod_raw}
[[ $data_dir =~ ^/home/[a-zA-Z0-9._/-]+$ ]] || fail 'Data directory must be an absolute path under the service user home, with no spaces.'
data_dir=$(realpath -m -- "$data_dir")
[[ $data_dir == "$run_home/"* && $data_dir != "$run_home/" ]] || fail 'Data directory must be inside the service user home.'
ssh_cmd='ssh -o BatchMode=yes -o ConnectTimeout=10'

# Refuse an overlapping legacy deletion/transfer schedule before changing anything.
if command -v crontab >/dev/null; then
    for cron_user in "$run_user" root; do
        if crontab -u "$cron_user" -l 2>/dev/null | awk '!/^[[:space:]]*#/ && (/aotodelete[.]sh/ || /rsync.*navpod_direct/) {found=1} END {exit !found}'; then
            fail "Legacy NavPod cron entries for $cron_user. Remove them before migrating (see README)."
        fi
    done
fi

packages=()
if [[ ! -x /usr/bin/python3 ]]; then packages+=(python3); fi
if $syncthing && ! command -v syncthing >/dev/null; then packages+=(syncthing); fi
if [[ -n $station ]] && ! command -v rsync >/dev/null; then packages+=(rsync); fi
if (( ${#packages[@]} )); then
    apt-get update
    apt-get install -y "${packages[@]}"
fi
if [[ -n $station ]]; then
    runuser -u "$run_user" -- env HOME="$run_home" ssh -o BatchMode=yes -o ConnectTimeout=10 \
        "$status_target" "test -d \"\$HOME/navpod_direct/$station/status\" && test -w \"\$HOME/navpod_direct/$station/status\" && command -v rsync >/dev/null" ||
        fail 'SSH check failed. Confirm the host key, public key, remote directory and rsync (see README).'
fi

getent group dialout >/dev/null
usermod -aG dialout "$run_user"
runuser -u "$run_user" -- mkdir -p -- "$data_dir/status"
install -d -m 0755 /etc/navpod /usr/local/lib/navpod

{
    printf 'DATA_DIR=%s\nF9P_DEV=%s\nBAUD=%s\n' "$data_dir" "$device" "$baud"
    printf 'STATUS_TARGET=%s\nSTATION=%s\n' "$status_target" "$station"
    printf 'RSYNC_RSH="%s"\n' "$ssh_cmd"
} > /etc/navpod/station.conf

for script in "$repo"/scripts/*.sh; do
    install -m 0755 "$script" /usr/local/lib/navpod/
done
install -m 0644 "$repo/scripts/logger.py" /usr/local/lib/navpod/logger.py
for unit in navpod-uart-logger.service navpod-status.service navpod-status.timer \
    navpod-clean.service navpod-clean.timer navpod-status-sync.service navpod-status-sync.timer; do
    install -m 0644 "$repo/systemd/$unit" "/etc/systemd/system/$unit"
    if [[ $unit == *.service ]]; then
        dropin=/etc/systemd/system/$unit.d
        install -d -m 0755 "$dropin"
        printf '[Service]\nUser=%s\nEnvironment=HOME=%s\n' "$run_user" "$run_home" > "$dropin/10-station-user.conf"
    fi
done

systemctl daemon-reload
systemctl enable navpod-uart-logger.service navpod-status.timer navpod-clean.timer
systemctl restart navpod-uart-logger.service navpod-status.timer navpod-clean.timer
if [[ -n $station ]]; then
    systemctl enable navpod-status-sync.timer
    systemctl restart navpod-status-sync.timer
else
    systemctl disable --now navpod-status-sync.timer
fi
if $syncthing; then
    # Use the same user configuration as the manual's systemctl --user setup.
    loginctl enable-linger "$run_user"
    systemctl --user --machine="$run_user@.host" enable --now syncthing.service
fi
systemctl start navpod-status.service
printf 'NavPod installed. Data directory: %s\n' "$data_dir"
if [[ ! -c $device ]]; then printf 'Waiting for F9P at %s\n' "$device"; fi
