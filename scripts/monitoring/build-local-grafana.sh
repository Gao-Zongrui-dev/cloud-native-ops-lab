#!/usr/bin/env bash
# Build the local kind fallback from an upstream Grafana release (.deb).
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || "$(hostname -s)" != cloud-ops-node1 || "$(uname -m)" != x86_64 ]]; then
  printf 'Usage on cloud-ops-node1 (amd64): %s /path/to/grafana-13.0.15-amd64.deb [OFFICIAL_ECR_DEBIAN_DIGEST]\n' "$0" >&2
  exit 2
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
package="$(realpath -- "$1")"
expected_sha=d821d6dec1829baf3e81c99f197fced4a62f16331dc4df487d83a7ce5ba58e5c
base_tag=public.ecr.aws/docker/library/debian:trixie-slim
image=localhost/cloud-ops-grafana:13.0.15-local
context=kind-cloud-ops-lab

kubectl --context "$context" get node cloud-ops-lab-control-plane >/dev/null
if [[ ! -f "$package" ]]; then
  printf 'Grafana package not found: %s\n' "$package" >&2
  exit 1
fi
printf '%s  %s\n' "$expected_sha" "$package" | sha256sum -c -

# Build against the local rootful engine used by kind, not an arbitrary
# Docker context or rootless/remote engine selected in the shell.
unset DOCKER_CONTEXT DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH BUILDX_BUILDER
export DOCKER_HOST=unix:///var/run/docker.sock
export KIND_EXPERIMENTAL_PROVIDER=docker

# Fetch only Docker's verified Debian base from ECR. The optional digest
# reproduces the base used in a prior build instead of resolving a mutable tag.
base_repo=public.ecr.aws/docker/library/debian
requested_base="${2:-$base_tag}"
base_digest="$requested_base"
if [[ "$requested_base" == "$base_tag" ]]; then
  if ! docker image inspect "$base_tag" >/dev/null 2>&1; then
    docker pull --platform linux/amd64 "$base_tag"
  fi
  base_digest=
  while IFS= read -r repo_digest; do
    if [[ "$repo_digest" == "$base_repo"@sha256:* ]]; then
      base_digest="$repo_digest"
      break
    fi
  done < <(docker image inspect "$base_tag" --format '{{range .RepoDigests}}{{println .}}{{end}}')
elif [[ "$requested_base" == sha256:* ]]; then
  base_digest="$base_repo@$requested_base"
fi
if [[ ! "$base_digest" =~ ^public\.ecr\.aws/docker/library/debian@sha256:[0-9a-f]{64}$ ]]; then
  printf 'A pinned digest for the official ECR Debian base is required.\n' >&2
  exit 1
fi
if ! docker image inspect "$base_digest" >/dev/null 2>&1; then
  docker pull --platform linux/amd64 "$base_digest"
fi
if [[ "$(docker image inspect "$base_digest" --format '{{.Os}}/{{.Architecture}}')" != linux/amd64 ]]; then
  printf 'Base image must be linux/amd64.\n' >&2
  exit 1
fi
printf 'Pinned Debian base: %s\n' "$base_digest"

build_dir="$(mktemp -d)"
trap 'rm -f -- "$build_dir/Dockerfile" "$build_dir/grafana.deb"; rmdir -- "$build_dir"' EXIT
cp -- "$script_dir/Dockerfile.grafana" "$build_dir/Dockerfile"
cp -- "$package" "$build_dir/grafana.deb"
docker build --platform linux/amd64 --pull=false \
  --build-arg "BASE_IMAGE=$base_digest" --tag "$image" "$build_dir"
docker run --rm --network none "$image" -v
docker image inspect "$image" --format 'Local Grafana image ID: {{.Id}}'
kind load docker-image --name cloud-ops-lab "$image"
printf 'Loaded local Grafana image: %s\n' "$image"
