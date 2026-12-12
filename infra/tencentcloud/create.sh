#!/usr/bin/env bash
# Default to a fresh infrastructure plan. Apply requires review and confirmation.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"

mode="${1:-plan}"
if [[ $# -gt 1 || ( "$mode" != plan && "$mode" != apply ) ]]; then
    echo "Usage: bash create.sh [plan|apply]" >&2
    exit 2
fi

if [[ ! -f terraform.tfvars ]]; then
    echo "Copy terraform.tfvars.example to terraform.tfvars and fill in the quoted configuration." >&2
    exit 1
fi

tofu init -input=false -lockfile=readonly
tofu validate

if [[ "$(tofu workspace show)" != default ]]; then
    echo "Use the dedicated lab directory and its default workspace." >&2
    exit 1
fi
# Never reuse a populated state for a new lab. Preserve partial creations for
# recovery with destroy.sh rather than planning changes to existing resources.
if [[ -f terraform.tfstate ]]; then
    state="$(tofu state list)"
    if [[ -n "$state" ]]; then
        echo "Local state is not empty; review and clean up the previous lab first." >&2
        exit 1
    fi
fi

# Keep the exact plan private and remove it when the command exits.
mkdir -p .private
plan_dir="$(mktemp -d .private/create.XXXXXXXX)"
plan="$plan_dir/lab.tfplan"
trap 'rm -f -- "$plan"; rmdir -- "$plan_dir"' EXIT

tofu plan -input=false -var-file=terraform.tfvars -out="$plan"
tofu show -json "$plan" | python3 plan_guard.py create

if [[ "$mode" == apply ]]; then
    echo "Confirm the selected account, region, resource scope and total cost before proceeding."
    read -rp 'Type CREATE-LAB to apply this exact plan: ' confirmation
    if [[ "$confirmation" != CREATE-LAB ]]; then
        echo "Creation cancelled."
        exit 1
    fi
    tofu apply -input=false "$plan"
fi
