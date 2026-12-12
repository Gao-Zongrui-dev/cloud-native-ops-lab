#!/usr/bin/env bash
set -euo pipefail

image=cloud-ops-project/cloud-provider-kind:v0.12.0-local
release_sha256=5716aca8f01a85172c12f3b6329c70f151bec02c91b6f600c9f230845ee138e6
base_tag=docker.io/library/docker:29-cli
ecr_base_tag=public.ecr.aws/docker/library/docker:29-cli
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ $# -ge 1 && $# -le 2 ]] ||
    fail "Usage: bash $0 RELEASE_ARCHIVE [OFFICIAL_DOCKER_CLI_BASE]"
[[ $(hostname -s) == cloud-ops-node1 && $(uname -m) == x86_64 ]] ||
    fail "Run on the project Linux amd64 node1."
for tool in docker python3; do
    command -v "$tool" >/dev/null || fail "Missing command: $tool"
done
archive=$1
[[ -f $archive ]] || fail "Release archive not found."

build_dir=$(mktemp -d)
cleanup() {
    rm -f -- "$build_dir/cloud-provider-kind"
    rmdir -- "$build_dir"
}
trap cleanup EXIT

# Check the official archive and extract just the executable. Python's standard
# library avoids requiring a separate tar package and never extracts paths.
python3 - "$archive" "$build_dir/cloud-provider-kind" "$release_sha256" <<'PY'
import hashlib
import shutil
import sys
import tarfile

archive, output, expected = sys.argv[1:]
with open(archive, "rb") as source:
    digest = hashlib.sha256()
    for block in iter(lambda: source.read(1024 * 1024), b""):
        digest.update(block)
    if digest.hexdigest() != expected:
        raise SystemExit("Release archive SHA256 does not match upstream.")
    print(f"Release archive SHA256 verified: {expected}")
    source.seek(0)
    with tarfile.open(fileobj=source, mode="r:gz") as release:
        executables = [member for member in release.getmembers()
                       if member.name in ("cloud-provider-kind", "./cloud-provider-kind")]
        if len(executables) != 1 or not executables[0].isfile():
            raise SystemExit("Expected exactly one regular release executable.")
        with release.extractfile(executables[0]) as binary, open(output, "xb") as target:
            shutil.copyfileobj(binary, target)
PY
chmod 0755 "$build_dir/cloud-provider-kind"

# Match the rootful engine used by the dedicated kind cluster, not a remote
# Docker context that happens to be selected by the operator.
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
requested_base=${2:-$base_tag}
base_image=$requested_base
if [[ $requested_base == "$base_tag" || $requested_base == "$ecr_base_tag" ]]; then
    base_image=
    if ! docker image inspect "$requested_base" >/dev/null 2>&1; then
        docker pull --platform linux/amd64 "$requested_base"
    fi
    # Resolve the upstream runtime tag to an immutable digest. The digest may
    # be listed with or without the Docker Hub registry/namespace prefix.
    while IFS= read -r repo_digest; do
        case $repo_digest in
            docker@sha256:*|library/docker@sha256:*|docker.io/library/docker@sha256:*)
                if [[ $requested_base == "$base_tag" ]]; then
                    base_image="docker.io/library/docker@${repo_digest##*@}"
                    break
                fi
                ;;
            public.ecr.aws/docker/library/docker@sha256:*)
                if [[ $requested_base == "$ecr_base_tag" ]]; then
                    base_image=$repo_digest
                    break
                fi
                ;;
        esac
    done < <(docker image inspect "$requested_base" --format '{{range .RepoDigests}}{{println .}}{{end}}')
fi
[[ $base_image =~ ^(docker\.io/library/docker|public\.ecr\.aws/docker/library/docker)@sha256:[0-9a-f]{64}$ ]] ||
    fail "A pinned digest for the official Docker CLI base image is required."
if ! docker image inspect "$base_image" >/dev/null 2>&1; then
    docker pull --platform linux/amd64 "$base_image"
fi
[[ $(docker image inspect "$base_image" --format '{{.Os}}/{{.Architecture}}') == linux/amd64 ]] ||
    fail "Base image platform must be linux/amd64."
printf 'Base image: %s\n' "$base_image"

# Avoid replacing an unrelated image with the project-local tag.
if docker image inspect "$image" >/dev/null 2>&1; then
    [[ $(docker image inspect "$image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.release-sha256"}}') == "$release_sha256" ]] ||
        fail "An unrelated image already uses the project-local tag."
fi

docker build --platform linux/amd64 --pull=false \
    --build-arg "BASE_IMAGE=$base_image" \
    --build-arg "RELEASE_SHA256=$release_sha256" \
    --file "$script_dir/Dockerfile.controller" --tag "$image" "$build_dir"

# Check the binary can run without access to the daemon or the network.
docker run --rm --network none "$image" list-images
docker image inspect "$image" --format 'Local controller image: {{.Id}}'
