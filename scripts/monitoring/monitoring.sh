#!/usr/bin/env bash
# Deploy and inspect the small monitoring stack on the project kind cluster.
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
Usage: monitoring.sh deploy [--local-grafana | --official-grafana]
       monitoring.sh verify | verify-probes | drill --confirm | cleanup --confirm

deploy defaults to the official image on a fresh install, and preserves the
local Grafana image on an existing fallback deployment. Use an explicit option
to switch sources.

verify-probes validates Prometheus and Blackbox without requiring Grafana.
drill temporarily stops the single application replica and restores it.
cleanup deletes this project's monitoring namespace and temporary data.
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
    printf 'Run this script on cloud-ops-node1.\n' >&2
    exit 1
  fi
  kube get node cloud-ops-lab-control-plane >/dev/null
}

# Read Prometheus over the Kubernetes API proxy. No public port is required.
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
    sys.exit("Expected exactly one Prometheus series")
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
  printf 'Timed out waiting for %s = %s\n' "$query" "$expected" >&2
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
    sys.exit("Grafana database is not ready")
print("Grafana database:", data["database"])
'
}

create_admin_secret() (
  # A temporary private file avoids placing the password in command arguments.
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
      printf 'Existing monitoring namespace lacks the project owner label.\n' >&2
      return 1
    fi
  fi
  # Preserve the selected local fallback on routine deployment reruns. Switching
  # back to the official registry requires an explicit operator choice.
  current_image=
  if [[ -n "$existing_namespace" ]]; then
    current_image="$(monitor get deployment grafana --ignore-not-found \
      -o jsonpath='{.spec.template.spec.containers[?(@.name=="grafana")].image}')"
  fi
  if [[ "$selection" == --local-grafana || ( -z "$selection" && "$current_image" == "$local_grafana_image" ) ]]; then
    apply_dir="$local_manifest_dir"
  fi
  if [[ ! -f "$apply_dir/kustomization.yml" ]]; then
    printf 'Monitoring Kustomization not found: %s\n' "$apply_dir" >&2
    return 1
  fi
  printf 'Monitoring manifest: %s\n' "$apply_dir"
  kube apply -f "$manifest_dir/namespace.yml"
  # Preserve the bootstrap credential across ordinary deployment reruns.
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
  printf 'Timed out waiting for alert state: %s\n' "$wanted" >&2
  return 1
}

restore_application() {
  local replicas
  replicas="$(app get deployment "$app_deployment" -o jsonpath='{.spec.replicas}')" || return 1
  case "$replicas" in
    0) app scale "deployment/$app_deployment" --current-replicas=0 --replicas=1 || return 1 ;;
    1) ;;
    *) printf 'Replica count changed during the drill: %s\n' "$replicas" >&2; return 1 ;;
  esac
  app rollout status "deployment/$app_deployment" --timeout=120s
}

drill() (
  # Alert evaluation and recovery depend on probes, not Grafana.
  verify-probes
  if [[ "$(app get deployment "$app_deployment" -o jsonpath='{.spec.replicas}')" != 1 ]]; then
    printf 'This drill requires exactly one application replica.\n' >&2
    return 1
  fi
  # The project has one replica, so this intentionally interrupts its health
  # endpoint. Restore on errors and ordinary terminal interruptions as well.
  app scale "deployment/$app_deployment" --current-replicas=1 --replicas=0
  trap 'restore_application || printf "Restore failed: run the recovery command in the monitoring runbook.\n" >&2' EXIT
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
    printf 'Monitoring namespace is already absent.\n'
    return 0
  fi
  owner="$(kube get namespace "$namespace" -o jsonpath='{.metadata.labels.app\.kubernetes\.io/part-of}')"
  if [[ "$owner" != cloud-ops-project ]]; then
    printf 'Monitoring namespace is missing or lacks the project owner label; no cleanup performed.\n' >&2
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
