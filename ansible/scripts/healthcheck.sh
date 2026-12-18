#!/usr/bin/env bash
# 项目实验环境的只读巡检。可选的第一个参数为磁盘使用率告警阈值（百分比）。
set -u -o pipefail
export LC_ALL=C

if (( $# > 1 )); then
  printf 'ERROR: 最多只允许传入一个磁盘使用率阈值参数\n' >&2
  exit 2
fi

threshold_input=${1:-80}
case "$threshold_input" in
  ''|*[!0-9]*) printf 'ERROR: 磁盘使用率阈值必须为 1 到 100 的整数\n' >&2; exit 2 ;;
esac
# 强制按十进制解析，避免 08 等输入触发 Bash 的八进制解析。
threshold=$((10#$threshold_input))
if (( threshold < 1 || threshold > 100 )); then
  printf 'ERROR: 磁盘使用率阈值必须为 1 到 100 的整数\n' >&2
  exit 2
fi

status=0
printf 'Cloud Ops 主机巡检\n'
printf '主机名：%s\n' "$(hostname)"
printf '平均负载（1/5/15 分钟）：%s\n' "$(cut -d ' ' -f 1-3 /proc/loadavg)"

disk=$(df -P / | awk 'NR == 2 {gsub(/%/, "", $5); print $5}')
if [[ "$disk" =~ ^[0-9]+$ ]]; then
  printf '根文件系统使用率：%s%%（告警阈值：%s%%）\n' "$disk" "$threshold"
  if (( disk >= threshold )); then status=1; fi
else
  printf 'ERROR: 无法获取根文件系统使用率\n' >&2
  status=1
fi

memory=$(awk '/^MemTotal:/ {total=$2} /^MemAvailable:/ {available=$2} END {if (total > 0 && available > 0) printf "%.1f", (total-available)*100/total; else exit 1}' /proc/meminfo)
if [[ -n "$memory" ]]; then
  printf '内存使用率（根据 MemAvailable 估算）：%s%%\n' "$memory"
else
  printf 'ERROR: 无法获取内存使用率\n' >&2
  status=1
fi

for service in sshd chronyd nginx; do
  if systemctl is-active --quiet "$service"; then
    printf '服务 %-8s：active（运行中）\n' "$service"
  else
    printf '服务 %-8s：not active（未运行）\n' "$service"
    status=1
  fi
done

if command -v getenforce >/dev/null 2>&1; then
  printf 'SELinux 状态：%s\n' "$(getenforce)"
else
  printf 'SELinux 状态：getenforce 命令不可用\n'
fi

# 保留固定的总体状态标记，便于兼容已有巡检记录和自动化判断。
if (( status == 0 )); then
  printf 'Overall: OK\n'
else
  printf 'Overall: ATTENTION\n'
fi
exit "$status"
