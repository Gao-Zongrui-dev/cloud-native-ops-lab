#!/usr/bin/env bash
set -euo pipefail

image=localhost/cloud-ops-project/envoyproxy/envoy:v1.33.2
# Official signed release checksum, recorded after verification against the
# upstream Envoy maintainers' release key (see gateway-runbook.md).
release_sha256=bd2ff87c5efc95fd7880d710915f573c1aab4d9c55d8da886dcd91df43fad741
default_base=public.ecr.aws/docker/library/debian:trixie-slim
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ $# -ge 1 && $# -le 2 ]] || fail "Usage: bash $0 RELEASE_BINARY [OFFICIAL_RUNTIME_BASE]"
[[ $(hostname -s) == cloud-ops-node1 && $(uname -m) == x86_64 ]] ||
    fail "Run on the project Linux amd64 node1."
for tool in docker sha256sum; do
    command -v "$tool" >/dev/null || fail "Missing command: $tool"
done
binary=$1
[[ -f $binary ]] || fail "Envoy binary not found."
actual_sha256=$(sha256sum < "$binary")
[[ ${actual_sha256%% *} == "$release_sha256" ]] || fail "Envoy SHA256 does not match the upstream release."
printf 'Envoy release SHA256 verified: %s\n' "$release_sha256"

# Select only Docker's own runtime images shipped through its verified ECR
# publisher. Require an immutable digest for the build, rather than a tag.
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
requested_base=${2:-$default_base}
base_image=$requested_base
case $requested_base in
    public.ecr.aws/docker/library/debian:trixie-slim|public.ecr.aws/docker/library/debian:bookworm-slim|public.ecr.aws/docker/library/ubuntu:22.04)
        if ! docker image inspect "$requested_base" >/dev/null 2>&1; then
            docker pull --platform linux/amd64 "$requested_base"
        fi
        base_repo=${requested_base%:*}
        base_image=
        while IFS= read -r repo_digest; do
            if [[ $repo_digest == "$base_repo"@sha256:* ]]; then
                base_image=$repo_digest
                break
            fi
        done < <(docker image inspect "$requested_base" --format '{{range .RepoDigests}}{{println .}}{{end}}')
        ;;
esac
[[ $base_image =~ ^public\.ecr\.aws/docker/library/(debian|ubuntu)@sha256:[0-9a-f]{64}$ ]] ||
    fail "A pinned official Debian or Ubuntu ECR base is required."
if ! docker image inspect "$base_image" >/dev/null 2>&1; then
    docker pull --platform linux/amd64 "$base_image"
fi
[[ $(docker image inspect "$base_image" --format '{{.Os}}/{{.Architecture}}') == linux/amd64 ]] ||
    fail "Runtime base architecture must be linux/amd64."
printf 'Pinned runtime base: %s\n' "$base_image"

if docker image inspect "$image" >/dev/null 2>&1; then
    [[ $(docker image inspect "$image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.envoy-sha256"}}') == "$release_sha256" ]] ||
        fail "An unrelated image already uses the project-local Envoy tag."
fi

build_dir=$(mktemp -d)
cleanup() {
    rm -f -- "$build_dir/envoy" "$build_dir/envoy-entrypoint.sh"
    rmdir -- "$build_dir"
}
trap cleanup EXIT
cp -- "$binary" "$build_dir/envoy"
cp -- "$script_dir/envoy-entrypoint.sh" "$build_dir/envoy-entrypoint.sh"
# Verify the byte copy before it is used as build context.
copied_sha256=$(sha256sum < "$build_dir/envoy")
[[ ${copied_sha256%% *} == "$release_sha256" ]] || fail "Copied Envoy binary failed SHA256 verification."

docker build --platform linux/amd64 --pull=false \
    --build-arg "BASE_IMAGE=$base_image" \
    --build-arg "RELEASE_SHA256=$release_sha256" \
    --file "$script_dir/Dockerfile.envoy" --tag "$image" "$build_dir"

# Test the exact entrypoint shape used by cloud-provider-kind without attaching
# any host socket, opening a network or starting a Gateway proxy.
version=$(docker run --rm --tty --network none --user=0 "$image" bash -c '
    set -e
    test "$(id -u)" != 0
    test -w /home/envoy
    p=$(mktemp /home/envoy/.startup-test.XXXXXX)
    rm -f "$p"
    printf "stdout writable\\n" >/dev/stdout
    printf "stderr writable\\n" >/dev/stderr
    envoy --version' 2>&1)
printf '%s\n' "$version"
[[ $version == *"/1.33.2/"* ]] || fail "Unexpected binary version."
docker image inspect "$image" --format 'Local Envoy image ID: {{.Id}}'
