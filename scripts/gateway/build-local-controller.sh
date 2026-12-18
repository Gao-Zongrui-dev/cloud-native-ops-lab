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
    fail "用法：bash $0 RELEASE_ARCHIVE [OFFICIAL_DOCKER_CLI_BASE]"
[[ $(hostname -s) == cloud-ops-node1 && $(uname -m) == x86_64 ]] ||
    fail "请在本项目的 Linux amd64 节点 cloud-ops-node1 上运行。"
for tool in docker python3; do
    command -v "$tool" >/dev/null || fail "缺少命令：$tool"
done
archive=$1
[[ -f $archive ]] || fail "未找到发布归档文件。"

build_dir=$(mktemp -d)
cleanup() {
    rm -f -- "$build_dir/cloud-provider-kind"
    rmdir -- "$build_dir"
}
trap cleanup EXIT

# 校验官方发布归档后，仅提取可执行文件。使用 Python 标准库，
# 无需额外安装 tar 工具，也不直接解压归档中的路径。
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
        raise SystemExit("发布归档的 SHA256 校验值与上游不一致。")
    print(f"发布归档 SHA256 校验通过：{expected}")
    source.seek(0)
    with tarfile.open(fileobj=source, mode="r:gz") as release:
        executables = [member for member in release.getmembers()
                       if member.name in ("cloud-provider-kind", "./cloud-provider-kind")]
        if len(executables) != 1 or not executables[0].isfile():
            raise SystemExit("发布归档中应只有一个常规可执行文件。")
        with release.extractfile(executables[0]) as binary, open(output, "xb") as target:
            shutil.copyfileobj(binary, target)
PY
chmod 0755 "$build_dir/cloud-provider-kind"

# 使用专用 kind 集群所依赖的本地 rootful Docker Engine，
# 避免因操作者当前选择的 Docker context 而误连远程引擎。
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
requested_base=${2:-$base_tag}
base_image=$requested_base
if [[ $requested_base == "$base_tag" || $requested_base == "$ecr_base_tag" ]]; then
    base_image=
    if ! docker image inspect "$requested_base" >/dev/null 2>&1; then
        docker pull --platform linux/amd64 "$requested_base"
    fi
    # 将上游运行时镜像标签解析为不可变的摘要。
    # Docker Hub 仓库地址或命名空间前缀可能显示，也可能省略。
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
    fail "官方 Docker CLI 基础镜像必须使用固定摘要。"
if ! docker image inspect "$base_image" >/dev/null 2>&1; then
    docker pull --platform linux/amd64 "$base_image"
fi
[[ $(docker image inspect "$base_image" --format '{{.Os}}/{{.Architecture}}') == linux/amd64 ]] ||
    fail "基础镜像平台必须为 linux/amd64。"
printf '基础镜像：%s\n' "$base_image"

# 防止此项目的本地镜像标签覆盖其他镜像。
if docker image inspect "$image" >/dev/null 2>&1; then
    [[ $(docker image inspect "$image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.release-sha256"}}') == "$release_sha256" ]] ||
        fail "本项目的本地镜像标签已被其他镜像占用。"
fi

docker build --platform linux/amd64 --pull=false \
    --build-arg "BASE_IMAGE=$base_image" \
    --build-arg "RELEASE_SHA256=$release_sha256" \
    --file "$script_dir/Dockerfile.controller" --tag "$image" "$build_dir"

# 验证可执行文件能否在不访问 Docker 守护进程及网络的情况下运行。
docker run --rm --network none "$image" list-images
docker image inspect "$image" --format '本地控制器镜像 ID：{{.Id}}'
