#!/usr/bin/env bash
set -euo pipefail

cluster=cloud-ops-lab
context=kind-cloud-ops-lab
namespace=cloud-ops
gateway=cloud-ops-lab-gateway
route=cloud-ops-lab-route
fault_route=cloud-ops-lab-fault
controller=cloud-ops-lab-gateway-controller
# 上游 Kubernetes 镜像发布清单中记录的固定摘要。
official_image=registry.k8s.io/cloud-provider-kind/cloud-controller-manager@sha256:1b97632e5dfec8f83c7e970cf18cedb9e6b707e272011d712cabf6ab59d323c9
local_image=cloud-ops-project/cloud-provider-kind:v0.12.0-local
release_sha256=5716aca8f01a85172c12f3b6329c70f151bec02c91b6f600c9f230845ee138e6
envoy_sha256=bd2ff87c5efc95fd7880d710915f573c1aab4d9c55d8da886dcd91df43fad741
local_envoy_registry=localhost/cloud-ops-project
local_envoy_image="$local_envoy_registry/envoyproxy/envoy:v1.33.2"
main_host=api.cloud-ops-lab.example
fault_host=fault.cloud-ops-lab.example
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
manifest_dir="$script_dir/../../k8s/gateway"

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

case "${1:-}" in
    setup|verify|drill|cleanup) action=$1 ;;
    *) printf '用法：bash %s {setup|verify|drill|cleanup}\n' "$0" >&2; exit 2 ;;
esac
[[ $# -eq 1 ]] || fail "必须且只能指定一个操作。"
[[ $(hostname -s) == cloud-ops-node1 ]] || fail "请在 cloud-ops-node1 上运行。"
for tool in docker kind kubectl curl python3; do
    command -v "$tool" >/dev/null || fail "缺少命令：$tool"
done

# 控制器会监听所连接 Docker 守护进程中的所有 kind 集群。
# 使用本地 rootful Docker 套接字，且节点上必须只有本项目的专用集群。
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
export KIND_EXPERIMENTAL_PROVIDER=docker
[[ $(kind get clusters) == "$cluster" ]] || fail "node1 上应只有 $cluster 这一个 kind 集群。"
security_options=$(docker info --format '{{json .SecurityOptions}}')
[[ $security_options != *rootless* ]] ||
    fail "此实验必须使用节点上已有的 rootful Docker Engine。"

temp_dir=$(mktemp -d)
kubeconfig="$temp_dir/kubeconfig"
response_file="$temp_dir/response.json"
fault_created=false

# 为本地 kind 集群生成专用 kubeconfig，避免使用操作者当前默认的其他集群配置。
kube() {
    kubectl --kubeconfig "$kubeconfig" --context "$context" --namespace "$namespace" "$@"
}

finish() {
    local rc=$?
    if [[ $fault_created == true ]]; then
        if ! kube delete httproute "$fault_route" --ignore-not-found --timeout=30s; then
            printf '清理失败，请通过 cleanup 操作移除临时故障路由。\n' >&2
            rc=1
        fi
    fi
    rm -f -- "$kubeconfig" "$response_file"
    rmdir -- "$temp_dir"
    exit "$rc"
}

trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
kind get kubeconfig --name "$cluster" > "$kubeconfig"
kube get namespace "$namespace" >/dev/null

ensure_owned() {
    local existing label
    existing=$(kube get "$1" "$2" --ignore-not-found -o name)
    if [[ -n $existing ]]; then
        label=$(kube get "$1" "$2" -o go-template='{{index .metadata.labels "app.kubernetes.io/managed-by"}}')
        [[ $label == cloud-ops-project ]] || fail "$existing 不属于本项目。"
    fi
}

controller_exists() {
    local names
    names=$(docker container ls -a --format '{{.Names}}')
    [[ $'\n'$names$'\n' == *$'\n'"$controller"$'\n'* ]]
}

check_controller() {
    local label
    label=$(docker inspect --format '{{index .Config.Labels "io.cloud-ops-project.gateway"}}' "$controller")
    [[ $label == true ]] || fail "容器 $controller 的归属不符合预期。"
    [[ $(docker inspect --format '{{.State.Running}}' "$controller") == true ]] ||
        fail "容器 $controller 未运行。"
}

check_provider_scope() {
    local load_balancers ingress_names gateways
    load_balancers=$(kube get service -A \
        -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}')
    ingress_names=$(kube get ingress -A -o name)
    [[ -z $load_balancers && -z $ingress_names ]] ||
        fail "发现其他 LoadBalancer 或 Ingress 资源，请核对控制器的归属。"
    if [[ -n $(kube get crd gateways.gateway.networking.k8s.io --ignore-not-found -o name) ]]; then
        gateways=$(kube get gateway -A \
            -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' |
            awk -v expected="$namespace/$gateway" '$0 != expected')
        [[ -z $gateways ]] || fail "其他 Gateway 正在依赖该集群的入口层。"
    fi
}

start_controller() {
    local other_controllers image source envoy_source envoy_registry current_registry
    local -a envoy_env=()
    source=${GATEWAY_CONTROLLER_SOURCE:-registry}
    case $source in
        registry) image=$official_image ;;
        local)
            image=$local_image
            [[ $(docker image inspect "$image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.release-sha256"}}' 2>/dev/null) == "$release_sha256" ]] ||
                fail "请先使用 build-local-controller.sh 构建并校验本地控制器镜像。"
            ;;
        *) fail "GATEWAY_CONTROLLER_SOURCE 的取值必须为 registry 或 local。" ;;
    esac
    # 仅显式选择 local 模式时更改控制器的镜像仓库前缀，
    # 始终保留上游镜像的原始名称与版本。
    envoy_source=${GATEWAY_ENVOY_SOURCE:-registry}
    envoy_registry=
    case $envoy_source in
        registry) ;;
        local)
            [[ $(docker image inspect "$local_envoy_image" --format '{{index .Config.Labels "io.cloud-ops-project.gateway.envoy-sha256"}}' 2>/dev/null) == "$envoy_sha256" ]] ||
                fail "请先使用 build-local-envoy.sh 构建并校验本地 Envoy 镜像。"
            envoy_registry=$local_envoy_registry
            envoy_env=(--env "CLOUD_PROVIDER_KIND_REGISTRY_URL=$envoy_registry")
            ;;
        *) fail "GATEWAY_ENVOY_SOURCE 的取值必须为 registry 或 local。" ;;
    esac
    other_controllers=$(docker ps --format '{{.Image}} {{.Names}}' |
        awk -v expected="$controller" '$1 ~ /cloud-provider-kind[\/:@]/ && $2 != expected {print $2}')
    [[ -z $other_controllers ]] || fail "检测到其他正在运行的 cloud-provider-kind 容器。"
    if controller_exists; then
        check_controller
        [[ $(docker inspect --format '{{.Config.Image}}' "$controller") == "$image" ]] ||
            fail "现有控制器使用了不同的镜像。"
        current_registry=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$controller" |
            awk -F= '$1 == "CLOUD_PROVIDER_KIND_REGISTRY_URL" {print substr($0, index($0, "=")+1)}')
        [[ $current_registry == "$envoy_registry" ]] || fail "切换 Envoy 镜像来源前，请先清理本项目的 Gateway。"
    else
        docker run -d --rm --name "$controller" \
            --label io.cloud-ops-project.gateway=true \
            --label "io.cloud-ops-project.gateway.image-source=$source" \
            --label "io.cloud-ops-project.gateway.envoy-source=$envoy_source" \
            --network host \
            -v /var/run/docker.sock:/var/run/docker.sock \
            "${envoy_env[@]}" \
            "$image" --gateway-channel standard
    fi
    printf '控制器镜像来源：%s\n' "$source"
    docker image inspect "$image" --format '控制器镜像 ID：{{.Id}}'
    if [[ $source == registry ]]; then
        printf '官方发布镜像引用：%s\n' "$official_image"
    else
        docker image inspect "$image" --format '发布归档 SHA256：{{index .Config.Labels "io.cloud-ops-project.gateway.release-sha256"}}；基础镜像：{{index .Config.Labels "io.cloud-ops-project.gateway.base-image"}}'
    fi
    printf 'Envoy 镜像来源：%s\n' "$envoy_source"
    if [[ $envoy_source == local ]]; then
        docker image inspect "$local_envoy_image" --format 'Envoy 镜像 ID：{{.Id}}；发布文件 SHA256：{{index .Config.Labels "io.cloud-ops-project.gateway.envoy-sha256"}}；基础镜像：{{index .Config.Labels "io.cloud-ops-project.gateway.base-image"}}'
    fi
}

wait_for_class() {
    local attempts
    for ((attempts=0; attempts<60; attempts++)); do
        if [[ $(kube get gatewayclass cloud-provider-kind \
            --ignore-not-found \
            -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null) == True ]]; then
            return
        fi
        sleep 2
    done
    docker logs --tail 50 "$controller" >&2 || true
    fail "GatewayClass 未进入 Accepted 状态。"
}

wait_for_route() {
    local name=$1 resolved=$2 reason=$3 observed generation attempts
    # 核对 observedGeneration，避免刚更新资源就误判上一版本的状态。
    for ((attempts=0; attempts<60; attempts++)); do
        observed=$(kube get httproute "$name" \
            -o jsonpath='{.metadata.generation}{"|"}{.status.parents[0].conditions[?(@.type=="Accepted")].status}{"|"}{.status.parents[0].conditions[?(@.type=="Accepted")].observedGeneration}{"|"}{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}{"|"}{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].observedGeneration}{"|"}{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].reason}')
        generation=${observed%%|*}
        if [[ $observed == "$generation|True|$generation|$resolved|$generation|$reason" ]]; then
            printf '%s: Accepted=True, ResolvedRefs=%s (%s)\n' "$name" "$resolved" "$reason"
            return
        fi
        sleep 2
    done
    kube describe httproute "$name" >&2
    fail "$name 未达到预期的路由状态。"
}

gateway_address() {
    local address
    address=$(kube get gateway "$gateway" -o jsonpath='{.status.addresses[0].value}')
    # 当前 Docker/VMware 实验环境使用 IPv4，必须确认已分配有效的 IPv4 地址。
    [[ $address =~ ^[0-9]+(\.[0-9]+){3}$ ]] || fail "Gateway 尚未分配 IPv4 地址。"
    printf '%s\n' "$address"
}

report_gateway_proxy() {
    local proxy registry actual_image expected_image
    proxy=$(docker ps --filter "label=io.x-k8s.cloud-provider-kind.gateway.name=$cluster/$namespace/$gateway" \
        --format '{{.Names}}')
    [[ -n $proxy && $proxy != *$'\n'* ]] || fail "此 Gateway 应只有一个正在运行的代理。"
    registry=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$controller" |
        awk -F= '$1 == "CLOUD_PROVIDER_KIND_REGISTRY_URL" {print substr($0, index($0, "=")+1)}')
    case $registry in
        '') expected_image=docker.io/envoyproxy/envoy:v1.33.2 ;;
        "$local_envoy_registry") expected_image=$local_envoy_image ;;
        *) fail "控制器配置的 Envoy 镜像仓库不符合预期。" ;;
    esac
    actual_image=$(docker inspect --format '{{.Config.Image}}' "$proxy")
    [[ $actual_image == "$expected_image" ]] || fail "Gateway 代理使用了非预期镜像：$actual_image"
    docker inspect --format 'Gateway 代理：{{.Name}}；镜像：{{.Config.Image}}；镜像 ID：{{.Image}}' "$proxy"
}

wait_for_proxy_removal() {
    local remaining attempts
    # cloud-provider-kind v0.12.0 使用集群名、命名空间及资源名为 Gateway 的 Envoy 容器打标签。
    # 等待控制器完成状态协调以移除代理，再停止 CCM。
    for ((attempts=0; attempts<30; attempts++)); do
        remaining=$(docker ps -a --filter \
            "label=io.x-k8s.cloud-provider-kind.gateway.name=$cluster/$namespace/$gateway" \
            --format '{{.Names}}')
        if [[ -z $remaining ]]; then
            printf 'Gateway 代理已移除。\n'
            return
        fi
        sleep 2
    done
    fail "Gateway 代理仍然存在，请在停止控制器前检查其日志。"
}

wait_for_http() {
    local address=$1 host=$2 path=$3 expected=$4 code attempts
    for ((attempts=0; attempts<30; attempts++)); do
        if code=$(curl --noproxy '*' --silent --show-error \
            --connect-timeout 3 --max-time 5 \
            --header "Host: $host" --output "$response_file" \
            --write-out '%{http_code}' "http://$address$path"); then
            if [[ $code == "$expected" ]]; then
                printf '%s%s HTTP %s\n' "$host" "$path" "$code"
                if [[ $expected == 200 ]]; then
                    cat "$response_file"
                    printf '\n'
                fi
                return
            fi
        fi
        sleep 2
    done
    fail "$host$path 未返回预期的 HTTP 状态码 $expected。"
}

check_health() {
    wait_for_http "$1" "$2" /health 200
    python3 - "$response_file" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as response:
    if json.load(response) != {"status": "ok"}:
        raise SystemExit("健康检查的响应内容不符合预期。")
PY
}

verify() {
    local address
    kube wait --for=condition=Programmed gateway/"$gateway" --timeout=120s
    wait_for_route "$route" True ResolvedRefs
    address=$(gateway_address)
    check_health "$address" "$main_host"
    wait_for_http "$address" "$main_host" /version 200
    python3 - "$response_file" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as response:
    version = json.load(response).get("version")
    if not isinstance(version, str) or not version:
        raise SystemExit("缺少应用版本信息。")
PY
    report_gateway_proxy
    kube get gateway,httproute -o wide
    kube get service cloud-ops-lab cloud-ops-lab-nodeport
}

case $action in
    setup)
        kube rollout status deployment/cloud-ops-lab --timeout=120s
        kube get service cloud-ops-lab cloud-ops-lab-nodeport
        check_provider_scope
        start_controller
        wait_for_class
        ensure_owned gateway "$gateway"
        ensure_owned httproute "$route"
        kube apply -f "$manifest_dir/gateway.yml"
        kube apply -f "$manifest_dir/http-route.yml"
        verify
        ;;
    verify)
        check_controller
        verify
        ;;
    drill)
        check_controller
        verify
        [[ -z $(kube get service cloud-ops-lab-missing --ignore-not-found -o name) ]] ||
            fail "发现本应不存在的故障演练 Service。"
        [[ -z $(kube get httproute "$fault_route" --ignore-not-found -o name) ]] ||
            fail "发现上次遗留的故障路由，请检查后再执行演练。"
        fault_created=true
        kube apply -f "$script_dir/backend-not-found.yml"
        wait_for_route "$fault_route" False BackendNotFound
        address=$(gateway_address)
        wait_for_http "$address" "$fault_host" /health 500
        check_health "$address" "$main_host"
        kube patch httproute "$fault_route" --type=json \
            -p '[{"op":"replace","path":"/spec/rules/0/backendRefs/0/name","value":"cloud-ops-lab"}]'
        wait_for_route "$fault_route" True ResolvedRefs
        check_health "$address" "$fault_host"
        check_health "$address" "$main_host"
        ;;
    cleanup)
        check_provider_scope
        # 先等待控制器同步资源删除状态，再停止控制器。
        if [[ -n $(kube get crd gateways.gateway.networking.k8s.io --ignore-not-found -o name) ]]; then
            ensure_owned httproute "$fault_route"
            ensure_owned httproute "$route"
            ensure_owned gateway "$gateway"
            if [[ -n $(kube get gateway "$gateway" --ignore-not-found -o name) ]]; then
                check_controller
            fi
            kube delete httproute "$fault_route" "$route" --ignore-not-found --timeout=60s
            kube delete gateway "$gateway" --ignore-not-found --timeout=60s
            wait_for_proxy_removal
        fi
        if controller_exists; then
            check_controller
            docker stop "$controller"
        fi
        kube get service cloud-ops-lab cloud-ops-lab-nodeport
        # 自动创建的 Gateway API CRD 与 GatewayClass 均为集群级资源。
        # 本次应用清理不删除这些资源。
        ;;
esac
