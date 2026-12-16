#!/bin/bash
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 007
home=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
dir=/var/log/agent-app
log=$dir/monitor.log
port=15034
case $(uname -m) in
    x86_64) app=agent-app-linux-x86 ;;
    aarch64|arm64) app=agent-app-linux-arm64 ;;
    *) echo '[ERROR] Unsupported architecture' >&2; exit 1 ;;
esac

fail() { echo "[ERROR] $*" >&2; exit 1; }

health_check() {
    local exe sockets candidate fd target
    local -a pids=()
    for exe in /proc/[0-9]*/exe; do
        [[ $exe -ef $home/$app ]] || continue
        candidate=${exe#/proc/}
        pids+=("${candidate%/exe}")
    done
    (( ${#pids[@]} )) || fail "$app process missing"
    echo "[OK] Process $app (PID candidates: ${pids[*]})"

    # The launcher and worker share an executable. Find the actual socket owner.
    sockets=$(awk -v p="$(printf '00000000:%04X' "$port")" \
        '$2==p && $4=="0A" {print $10}' /proc/net/tcp)
    [[ -n $sockets ]] || fail "0.0.0.0:$port not LISTEN"
    for candidate in "${pids[@]}"; do
        for fd in /proc/"$candidate"/fd/*; do
            target=$(readlink "$fd") || continue
            [[ $target =~ ^socket:\[([0-9]+)\]$ ]] || continue
            if grep -Fxq "${BASH_REMATCH[1]}" <<< "$sockets"; then
                pid=$candidate
                echo "[OK] 0.0.0.0:$port LISTEN (PID: $pid)"
                return 0
            fi
        done
    done
    fail "Port $port is not owned by $app or socket access denied"
}

firewall_check() {
    local status
    if status=$(sudo -n /usr/sbin/ufw status 2>&1); then
        case "$status" in
            'Status: active'*) echo '[OK] UFW active' ;;
            'Status: inactive'*) echo '[WARNING] UFW inactive' ;;
            *) echo '[WARNING] UFW status unknown' ;;
        esac
    else
        echo '[WARNING] UFW unavailable or permission denied'
    fi
}

cpu_sample() {
    # user through steal; guest time is already included in user/nice.
    awk '/^cpu / {for(i=2;i<=9;i++) t+=$i; printf "%.0f %.0f\n",t,$5+$6; exit}' /proc/stat
}

warn_over() {
    if awk -v v="$2" -v limit="$3" 'BEGIN {exit !(v>limit)}'; then
        echo "[WARNING] $1 threshold exceeded ($2% > $3%)"
    fi
}

resources() {
    local t0 i0 t1 i1
    read -r t0 i0 < <(cpu_sample)
    sleep 1
    read -r t1 i1 < <(cpu_sample)
    (( t1 > t0 )) || fail 'CPU sample unavailable'
    cpu=$(awk -v t="$((t1-t0))" -v i="$((i1-i0))" 'BEGIN {printf "%.1f",100*(t-i)/t}')
    mem=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2}
        END {if(!t || a=="") exit 1; printf "%.1f",100*(t-a)/t}' /proc/meminfo)
    disk=$(df -P / | awk 'NR==2 {sub(/%$/,"",$5); print $5}')
    [[ $disk =~ ^[0-9]+$ ]] || fail 'Root usage unavailable'
    echo "CPU: $cpu%  MEM: $mem%  DISK_USED: $disk%"
    warn_over CPU "$cpu" 20
    warn_over MEM "$mem" 10
    warn_over DISK_USED "$disk" 80
}

append_log() (
    local line size=0 n file
    # Lock the directory so rotation and append use the same lock.
    flock -w 10 9 || fail 'Log lock timeout'
    line="[$(date '+%F %T')] PID:$pid CPU:$cpu% MEM:$mem% DISK_USED:$disk%"
    for file in "$log" "$log".{1..9}; do
        [[ ! -L $file && ( ! -e $file || -f $file ) ]] || fail "Invalid log path: $file"
    done
    if [[ -e $log ]]; then size=$(stat -c %s "$log"); fi
    if (( size + ${#line} + 1 > 10000000 )); then
        rm -f -- "$log.9"
        for ((n=8;n>=1;n--)); do
            if [[ -f $log.$n ]]; then mv -- "$log.$n" "$log.$((n+1))"; fi
        done
        mv -- "$log" "$log.1"
    fi
    printf '%s\n' "$line" >> "$log"
    echo "[INFO] Log appended: $log"
) 9<"$dir"

main() {
    echo '====== SYSTEM MONITOR RESULT ======'
    echo '[HEALTH CHECK]'
    health_check
    firewall_check
    echo '[RESOURCE MONITORING]'
    resources
    append_log
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main; fi
