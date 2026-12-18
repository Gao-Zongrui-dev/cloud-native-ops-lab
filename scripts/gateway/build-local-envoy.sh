#!/usr/bin/env bash
set -euo pipefail

image=localhost/cloud-ops-project/envoyproxy/envoy:v1.33.2
# 使用 Envoy 上游维护者的发布密钥验证签名后，记录官方发布校验值，
# 具体过程参见 gateway-runbook.md。
release_sha256=bd2ff87c5efc95fd7880d710915f573c1aab4d9c55d8da886dcd91df43fad741
default_base=public.ecr.aws/docker/library/debian:trixie-slim
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[[ $# -ge 1 && $# -le 2 ]] || fail "用法：bash $0 RELEASE_BINARY [OFFICIAL_RUNTIME_BASE]"
[[ $(hostname -s) == cloud-ops-node1 && $(uname -m) == x86_64 ]] ||
    fail "请在本项目的 Linux amd64 节点 cloud-ops-node1 上运行。"
for tool in docker sha256sum; do
    command -v "$tool" >/dev/null || fail "缺少命令：$tool"
done
binary=$1
[[ -f $binary ]] || fail "未找到 Envoy 可执行文件。"
actual_sha256=$(sha256sum < "$binary")
[[ ${actual_sha256%% *} == "$release_sha256" ]] || fail "Envoy 的 SHA256 校验值与上游发布版本不一致。"
printf 'Envoy 发布文件 SHA256 校验通过：%s\n' "$release_sha256"

# 仅选择 Docker 通过 ECR 已验证的发布者提供的官方运行时镜像。
# 构建时必须固定镜像摘要，而不是使用可变标签。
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
    fail "必须使用官方 ECR Debian 或 Ubuntu 基础镜像的固定摘要。"
if ! docker image inspect "$base_image" >/dev/null 2>&1; then
    docker pull --platform linux/amd64 "$base_image"
fi
[[ $(docker image inspect "$base_image" --format '{{.Os}}/{{.Architecture}}') == linux/amd64 ]] ||
    fail "运行时基础镜像的架构必须为 linux/amd64。"
printf '已固定的运行时基础镜像：%s\n' "$base_image"

if docker image inspect "$image" >/dev/null 2>&1; then
    [[ $(docker image inspect "$image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.envoy-sha256"}}') == "$release_sha256" ]] ||
        fail "本项目的本地 Envoy 镜像标签已被其他镜像占用。"
fi

build_dir=$(mktemp -d)
cleanup() {
    rm -f -- "$build_dir/envoy" "$build_dir/envoy-entrypoint.sh"
    rmdir -- "$build_dir"
}
trap cleanup EXIT
cp -- "$binary" "$build_dir/envoy"
cp -- "$script_dir/envoy-entrypoint.sh" "$build_dir/envoy-entrypoint.sh"
# 文件进入构建上下文前，校验复制后的内容是否保持一致。
copied_sha256=$(sha256sum < "$build_dir/envoy")
[[ ${copied_sha256%% *} == "$release_sha256" ]] || fail "复制后的 Envoy 可执行文件未通过 SHA256 校验。"

docker build --platform linux/amd64 --pull=false \
    --build-arg "BASE_IMAGE=$base_image" \
    --build-arg "RELEASE_SHA256=$release_sha256" \
    --file "$script_dir/Dockerfile.envoy" --tag "$image" "$build_dir"

# 验证 cloud-provider-kind 实际使用的容器入口形式，
# 不挂载宿主机套接字、不开放网络，也不启动 Gateway 代理。
version=$(docker run --rm --tty --network none --user=0 "$image" bash -c '
    set -e
    test "$(id -u)" != 0
    test -w /home/envoy
    p=$(mktemp /home/envoy/.startup-test.XXXXXX)
    rm -f "$p"
    printf "标准输出（stdout）可写\\n" >/dev/stdout
    printf "标准错误（stderr）可写\\n" >/dev/stderr
    envoy --version' 2>&1)
printf '%s\n' "$version"
[[ $version == *"/1.33.2/"* ]] || fail "可执行文件版本不符合预期。"
docker image inspect "$image" --format '本地 Envoy 镜像 ID：{{.Id}}'
