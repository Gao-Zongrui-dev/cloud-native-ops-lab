#!/usr/bin/env bash
# 部署并检查本项目 kind 集群中的轻量监控组件。
set -euo pipefail

namespace=cloud-ops-monitoring
context=kind-cloud-ops-lab
app_namespace=cloud-ops
app_deployment=cloud-ops-lab
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
manifest_dir="$script_dir/../../k8s/monitoring"
local_manifest_dir="$script_dir/../../k8s/monitoring-local-grafana"
local_grafana_image=localhost/cloud-ops-grafana:13.0.15-local

usage() {
  cat <<'EOF'
用法：monitoring.sh deploy [--local-grafana | --official-grafana]
       monitoring.sh verify | verify-probes | drill --confirm | cleanup --confirm

deploy 首次安装时默认使用官方镜像；已有部署若使用了本地 Grafana 备用镜像，
重复部署仍沿用本地镜像。切换镜像来源时需要显式指定对应参数。

verify-probes 检查 Prometheus 和 Blackbox Exporter，无需 Grafana。
drill 临时停止应用的唯一副本，并在演练后恢复。
cleanup 删除本项目的监控命名空间及临时数据。
EOF
}

kube() {
  kubectl --context "$context" "$@"
}

monitor() {
  kube --namespace "$namespace" "$@"
}

app() {
  kube --namespace "$app_namespace" "$@"
}

guard_target() {
  if [[ "$(hostname -s)" != cloud-ops-node1 ]]; then
    printf '请在 cloud-ops-node1 上运行此脚本。\n' >&2
    exit 1
  fi
  kube get node cloud-ops-lab-control-plane >/dev/null
}

# 通过 Kubernetes API 代理访问 Prometheus，无需对外开放端口。
prometheus_api() {
  kube --request-timeout=10s get --raw \
    "/api/v1/namespaces/$namespace/services/http:prometheus:http/proxy/api/v1/$1"
}

metric_value() {
  local query
  query="$(python3 -c 'import sys; from urllib.parse import quote; print(quote(sys.argv[1], safe=""))' "$1")"
  prometheus_api "query?query=$query" | python3 -c '
import json
import sys
data = json.load(sys.stdin)
results = data.get("data", {}).get("result", [])
if data.get("status") != "success" or len(results) != 1:
    sys.exit("Prometheus 查询应当恰好返回一条时间序列。")
print(results[0]["value"][1])
'
}

wait_metric() {
  local query="$1" expected="$2" observed attempt
  for (( attempt=1; attempt<=18; attempt++ )); do
    if observed="$(metric_value "$query")" && [[ "$observed" == "$expected" ]]; then
      printf '%s = %s\n' "$query" "$observed"
      return 0
    fi
    sleep 5
  done
  printf '等待 %s = %s 超时。\n' "$query" "$expected" >&2
  return 1
}

wait_deployments() {
  local deployment
  for deployment in "$@"; do
    monitor rollout status "deployment/$deployment" --timeout=300s
  done
}

verify-probes() {
  wait_deployments prometheus blackbox-exporter
  monitor get pods,services
  wait_metric 'up{job="cloud-ops-health"}' 1
  wait_metric 'probe_success{job="cloud-ops-health"}' 1
  wait_metric 'probe_http_status_code{job="cloud-ops-health"}' 200
}

verify() {
  verify-probes
  wait_deployments grafana
  kube --request-timeout=10s get --raw \
    "/api/v1/namespaces/$namespace/services/http:grafana:http/proxy/api/health" |
    python3 -c '
import json
import sys
data = json.load(sys.stdin)
if data.get("database") != "ok":
    sys.exit("Grafana 数据库尚未就绪。")
print("Grafana 数据库状态：", data["database"], sep="")
'
}

create_admin_secret() (
  # 使用仅限当前用户访问的临时文件，避免密码暴露在命令参数中。
  umask 077
  local secret_file
  secret_file="$(mktemp)"
  trap 'rm -f -- "$secret_file"' EXIT
  python3 -c 'import secrets; print(secrets.token_hex(24), end="")' > "$secret_file"
  monitor create secret generic grafana-admin --from-file="admin-password=$secret_file"
)

deploy() {
  app get service "$app_deployment" >/dev/null
  app rollout status "deployment/$app_deployment" --timeout=120s
  free -h
  df -h /
  local selection="${1:-}" apply_dir="$manifest_dir" current_image
  local existing_namespace owner
  existing_namespace="$(kube get namespace "$namespace" --ignore-not-found -o name)"
  if [[ -n "$existing_namespace" ]]; then
    owner="$(kube get namespace "$namespace" -o jsonpath='{.metadata.labels.app\.kubernetes\.io/part-of}')"
    if [[ "$owner" != cloud-ops-project ]]; then
      printf '已有监控命名空间不具有本项目归属标签。\n' >&2
      return 1
    fi
  fi
  # 重复部署时沿用已选定的本地备用镜像。
  # 切回官方镜像仓库必须由操作者显式指定。
  current_image=
  if [[ -n "$existing_namespace" ]]; then
    current_image="$(monitor get deployment grafana --ignore-not-found \
      -o jsonpath='{.spec.template.spec.containers[?(@.name=="grafana")].image}')"
  fi
  if [[ "$selection" == --local-grafana || ( -z "$selection" && "$current_image" == "$local_grafana_image" ) ]]; then
    apply_dir="$local_manifest_dir"
  fi
  if [[ ! -f "$apply_dir/kustomization.yml" ]]; then
    printf '未找到监控 Kustomization 配置：%s\n' "$apply_dir" >&2
    return 1
  fi
  printf '监控配置目录：%s\n' "$apply_dir"
  kube apply -f "$manifest_dir/namespace.yml"
  # 常规重复部署时保留初始化创建的凭据。
  if [[ -z "$(monitor get secret grafana-admin --ignore-not-found -o name)" ]]; then
    create_admin_secret
  fi
  kube apply -k "$apply_dir"
  verify
}

wait_alert() {
  local wanted="$1" attempt
  for (( attempt=1; attempt<=18; attempt++ )); do
    if prometheus_api alerts | python3 -c '
import json
import sys
data = json.load(sys.stdin)
if data.get("status") != "success":
    sys.exit(1)
states = {
    alert["state"] for alert in data["data"]["alerts"]
    if alert["labels"].get("alertname") == "CloudOpsHealthDown"
}
if sys.argv[1] == "firing":
    sys.exit("firing" not in states)
sys.exit(bool(states))
' "$wanted"; then
      printf 'CloudOpsHealthDown: %s\n' "$wanted"
      return 0
    fi
    sleep 5
  done
  printf '等待告警状态 %s 超时。\n' "$wanted" >&2
  return 1
}

restore_application() {
  local replicas
  replicas="$(app get deployment "$app_deployment" -o jsonpath='{.spec.replicas}')" || return 1
  case "$replicas" in
    0) app scale "deployment/$app_deployment" --current-replicas=0 --replicas=1 || return 1 ;;
    1) ;;
    *) printf '演练期间应用副本数发生变化：%s\n' "$replicas" >&2; return 1 ;;
  esac
  app rollout status "deployment/$app_deployment" --timeout=120s
}

drill() (
  # 告警判定与恢复取决于探测结果，不依赖 Grafana。
  verify-probes
  if [[ "$(app get deployment "$app_deployment" -o jsonpath='{.spec.replicas}')" != 1 ]]; then
    printf '执行此演练前，应用必须恰好有一个副本。\n' >&2
    return 1
  fi
  # 本项目仅有一个副本，因此演练会主动中断健康检查接口。
  # 发生错误或常规终端中断时，同样需要恢复应用。
  app scale "deployment/$app_deployment" --current-replicas=1 --replicas=0
  trap 'restore_application || printf "恢复失败，请执行监控运维手册中的恢复命令。\n" >&2' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  wait_metric 'up{job="cloud-ops-health"}' 1
  wait_metric 'probe_success{job="cloud-ops-health"}' 0
  wait_alert firing
  restore_application
  trap - EXIT
  wait_metric 'probe_success{job="cloud-ops-health"}' 1
  wait_alert resolved
)

cleanup() {
  local existing_namespace owner
  existing_namespace="$(kube get namespace "$namespace" --ignore-not-found -o name)"
  if [[ -z "$existing_namespace" ]]; then
    printf '监控命名空间已不存在。\n'
    return 0
  fi
  owner="$(kube get namespace "$namespace" -o jsonpath='{.metadata.labels.app\.kubernetes\.io/part-of}')"
  if [[ "$owner" != cloud-ops-project ]]; then
    printf '监控命名空间不存在或缺少本项目归属标签，未执行清理。\n' >&2
    return 1
  fi
  kube delete namespace "$namespace" --timeout=180s
}

case "${1:-}" in
  deploy)
    [[ $# == 1 || ( $# == 2 && ( "$2" == --local-grafana || "$2" == --official-grafana ) ) ]] || { usage >&2; exit 2; }
    guard_target
    deploy "${2:-}"
    ;;
  verify|verify-probes)
    [[ $# == 1 ]] || { usage >&2; exit 2; }
    guard_target
    "$1"
    ;;
  drill|cleanup)
    [[ $# == 2 && "$2" == --confirm ]] || { usage >&2; exit 2; }
    guard_target
    "$1"
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
