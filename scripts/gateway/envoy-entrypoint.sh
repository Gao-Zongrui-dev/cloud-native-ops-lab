#!/bin/sh
set -eu

# cloud-provider-kind 分配 TTY，以 root 身份启动代理，并将 Envoy 访问日志写入 /dev/stdout。
# tty 组具有 Docker PTY 的组写权限，切换至 Envoy 用户时保留该附加组，
# 无需修改设备的所有者或权限。
if [ "$(id -u)" = 0 ]; then
    [ -f /.dockerenv ] || { echo '该入口脚本仅允许在 Docker 容器内运行。' >&2; exit 1; }
    exec setpriv --reuid=envoy --regid=envoy --init-groups -- "$@"
fi
exec "$@"
