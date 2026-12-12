#!/usr/bin/env bash
set -euo pipefail

cluster=cloud-ops-lab
context=kind-cloud-ops-lab
namespace=cloud-ops
gateway=cloud-ops-lab-gateway
route=cloud-ops-lab-route
fault_route=cloud-ops-lab-fault
controller=cloud-ops-lab-gateway-controller
image=registry.k8s.io/cloud-provider-kind/cloud-controller-manager:v0.12.0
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
    *) printf 'Usage: bash %s {setup|verify|drill|cleanup}\n' "$0" >&2; exit 2 ;;
esac
[[ $# -eq 1 ]] || fail "Expected one action."
[[ $(hostname -s) == cloud-ops-node1 ]] || fail "Run on cloud-ops-node1."
for tool in docker kind kubectl curl python3; do
    command -v "$tool" >/dev/null || fail "Missing command: $tool"
done

# The provider watches all kind clusters in its Docker daemon. Use the local
# rootful socket and refuse any host where the dedicated cluster is not alone.
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
export KIND_EXPERIMENTAL_PROVIDER=docker
[[ $(kind get clusters) == "$cluster" ]] || fail "Expected only the $cluster kind cluster on node1."
security_options=$(docker info --format '{{json .SecurityOptions}}')
[[ $security_options != *rootless* ]] ||
    fail "This experiment requires the existing rootful Docker Engine."

temp_dir=$(mktemp -d)
kubeconfig="$temp_dir/kubeconfig"
response_file="$temp_dir/response.json"
fault_created=false

# Generate kubeconfig for the local kind cluster instead of using whichever
# cluster happens to be selected in the operator's normal kubeconfig.
kube() {
    kubectl --kubeconfig "$kubeconfig" --context "$context" --namespace "$namespace" "$@"
}

finish() {
    local rc=$?
    if [[ $fault_created == true ]]; then
        if ! kube delete httproute "$fault_route" --ignore-not-found --timeout=30s; then
            printf 'Cleanup failed; remove the temporary fault route with the cleanup action.\n' >&2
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
        [[ $label == cloud-ops-project ]] || fail "$existing is not owned by this project."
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
    [[ $label == true ]] || fail "Container $controller has an unexpected owner."
    [[ $(docker inspect --format '{{.State.Running}}' "$controller") == true ]] ||
        fail "Container $controller is not running."
}

check_provider_scope() {
    local load_balancers ingress_names gateways
    load_balancers=$(kube get service -A \
        -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}')
    ingress_names=$(kube get ingress -A -o name)
    [[ -z $load_balancers && -z $ingress_names ]] ||
        fail "Other LoadBalancer or Ingress resources exist; check provider ownership."
    if [[ -n $(kube get crd gateways.gateway.networking.k8s.io --ignore-not-found -o name) ]]; then
        gateways=$(kube get gateway -A \
            -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' |
            awk -v expected="$namespace/$gateway" '$0 != expected')
        [[ -z $gateways ]] || fail "Other Gateways depend on the cluster's entry layer."
    fi
}

start_controller() {
    local other_controllers
    other_controllers=$(docker ps --format '{{.Image}} {{.Names}}' |
        awk -v expected="$controller" '$1 ~ /cloud-provider-kind\// && $2 != expected {print $2}')
    [[ -z $other_controllers ]] || fail "An additional cloud-provider-kind container is running."
    if controller_exists; then
        check_controller
        [[ $(docker inspect --format '{{.Config.Image}}' "$controller") == "$image" ]] ||
            fail "The existing controller uses a different image."
    else
        docker run -d --rm --name "$controller" \
            --label io.cloud-ops-project.gateway=true \
            --network host \
            -v /var/run/docker.sock:/var/run/docker.sock \
            "$image" --gateway-channel standard
    fi
    docker image inspect "$image" --format 'Controller digest: {{join .RepoDigests " "}}'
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
    fail "GatewayClass did not become Accepted."
}

wait_for_route() {
    local name=$1 resolved=$2 reason=$3 observed generation attempts
    # ObservedGeneration avoids accepting stale status immediately after a patch.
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
    fail "$name did not reach the expected route status."
}

gateway_address() {
    local address
    address=$(kube get gateway "$gateway" -o jsonpath='{.status.addresses[0].value}')
    # The existing Docker/VMware lab uses IPv4. Require an allocated address.
    [[ $address =~ ^[0-9]+(\.[0-9]+){3}$ ]] || fail "No IPv4 Gateway address assigned."
    printf '%s\n' "$address"
}

wait_for_proxy_removal() {
    local remaining attempts
    # cloud-provider-kind v0.12.0 labels each Gateway's Envoy container with
    # its cluster/namespace/name. Wait for reconciliation before stopping CCM.
    for ((attempts=0; attempts<30; attempts++)); do
        remaining=$(docker ps -a --filter \
            "label=io.x-k8s.cloud-provider-kind.gateway.name=$cluster/$namespace/$gateway" \
            --format '{{.Names}}')
        if [[ -z $remaining ]]; then
            printf 'Gateway proxy removed.\n'
            return
        fi
        sleep 2
    done
    fail "Gateway proxy remains; inspect the controller logs before stopping it."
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
    fail "$host$path did not return HTTP $expected."
}

check_health() {
    wait_for_http "$1" "$2" /health 200
    python3 - "$response_file" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as response:
    if json.load(response) != {"status": "ok"}:
        raise SystemExit("Unexpected health response")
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
        raise SystemExit("Application version is missing")
PY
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
            fail "The deliberately missing Service already exists."
        [[ -z $(kube get httproute "$fault_route" --ignore-not-found -o name) ]] ||
            fail "A previous fault route exists; inspect it before running the drill again."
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
        # Let the running provider reconcile deletion before stopping it.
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
        # The generated Gateway API CRDs and class are cluster-wide resources.
        # Keep them; never delete them as part of this application cleanup.
        ;;
esac
