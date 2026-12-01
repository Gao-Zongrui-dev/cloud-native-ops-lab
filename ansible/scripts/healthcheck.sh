#!/usr/bin/env bash
# Read-only checks for the project lab. Optional first argument: disk threshold percent.
set -u -o pipefail
export LC_ALL=C

if (( $# > 1 )); then
  printf 'ERROR: provide at most one disk threshold argument\n' >&2
  exit 2
fi

threshold_input=${1:-80}
case "$threshold_input" in
  ''|*[!0-9]*) printf 'ERROR: disk threshold must be an integer from 1 to 100\n' >&2; exit 2 ;;
esac
# Force base-10 parsing so values such as 08 do not trigger Bash octal parsing.
threshold=$((10#$threshold_input))
if (( threshold < 1 || threshold > 100 )); then
  printf 'ERROR: disk threshold must be an integer from 1 to 100\n' >&2
  exit 2
fi

status=0
printf 'Cloud Ops host health check\n'
printf 'Host: %s\n' "$(hostname)"
printf 'Load average (1/5/15 min): %s\n' "$(cut -d ' ' -f 1-3 /proc/loadavg)"

disk=$(df -P / | awk 'NR == 2 {gsub(/%/, "", $5); print $5}')
if [[ "$disk" =~ ^[0-9]+$ ]]; then
  printf 'Root filesystem usage: %s%% (warning at %s%%)\n' "$disk" "$threshold"
  if (( disk >= threshold )); then status=1; fi
else
  printf 'ERROR: cannot determine root filesystem usage\n' >&2
  status=1
fi

memory=$(awk '/^MemTotal:/ {total=$2} /^MemAvailable:/ {available=$2} END {if (total > 0 && available > 0) printf "%.1f", (total-available)*100/total; else exit 1}' /proc/meminfo)
if [[ -n "$memory" ]]; then
  printf 'Memory used (estimated from MemAvailable): %s%%\n' "$memory"
else
  printf 'ERROR: cannot determine memory usage\n' >&2
  status=1
fi

for service in sshd chronyd nginx; do
  if systemctl is-active --quiet "$service"; then
    printf 'Service %-8s: active\n' "$service"
  else
    printf 'Service %-8s: not active\n' "$service"
    status=1
  fi
done

if command -v getenforce >/dev/null 2>&1; then
  printf 'SELinux: %s\n' "$(getenforce)"
else
  printf 'SELinux: getenforce unavailable\n'
fi

if (( status == 0 )); then
  printf 'Overall: OK\n'
else
  printf 'Overall: ATTENTION\n'
fi
exit "$status"
