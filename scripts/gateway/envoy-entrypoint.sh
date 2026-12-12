#!/bin/sh
set -eu

# cloud-provider-kind allocates a TTY, starts its proxy as root and writes the
# Envoy access log to /dev/stdout. The Docker PTY is group-writable by tty;
# retain that supplementary group when dropping to the Envoy user, instead
# of changing device ownership or permissions.
if [ "$(id -u)" = 0 ]; then
    [ -f /.dockerenv ] || { echo 'Run this entrypoint only inside Docker.' >&2; exit 1; }
    exec setpriv --reuid=envoy --regid=envoy --init-groups -- "$@"
fi
exec "$@"
