#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"

if [[ ! -f terraform.tfstate || ! -f terraform.tfvars ]]; then
    echo "Missing local state or variable file; check the original lab directory and cloud console." >&2
    exit 1
fi

tofu init -input=false -lockfile=readonly
if [[ "$(tofu workspace show)" != default ]]; then
    echo "Use the original lab directory and its default workspace." >&2
    exit 1
fi
state="$(tofu state list)"
printf '%s\n' "$state"
printf '%s\n' "$state" | python3 plan_guard.py state
if [[ -z "$state" ]]; then
    echo "State is empty; verify the cloud console for remaining resources and charges."
    exit 0
fi

# Keep a private copy until cloud-side release and billing checks are complete.
mkdir -p .private
backup="$(mktemp .private/state.XXXXXXXX.tfstate)"
cp terraform.tfstate "$backup"
echo "State backup: $backup"

plan_dir="$(mktemp -d .private/destroy.XXXXXXXX)"
plan="$plan_dir/lab.tfplan"
trap 'rm -f -- "$plan"; rmdir -- "$plan_dir"' EXIT

# Only apply the reviewed delete-only plan, never a second implicit plan.
tofu plan -destroy -input=false -var-file=terraform.tfvars -out="$plan"
tofu show -json "$plan" | python3 plan_guard.py destroy
echo "Verify the account, region and resource IDs in the plan against the cloud console."
read -rp 'Type DESTROY-LAB to apply this exact plan: ' confirmation
if [[ "$confirmation" != DESTROY-LAB ]]; then
    echo "Destruction cancelled; state backup retained."
    exit 1
fi
tofu apply -input=false "$plan"

remaining="$(tofu state list)"
if [[ -n "$remaining" ]]; then
    printf 'Resources remaining in state:\n%s\n' "$remaining" >&2
    exit 1
fi
echo "State is empty. Verify cloud resources and billing before closing the lab."
