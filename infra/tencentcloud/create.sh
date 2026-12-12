#!/usr/bin/env bash
# Default to an infrastructure plan. Apply is an explicit, interactive operation.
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

tofu init -input=false
tofu validate

if [[ "$mode" == plan ]]; then
    tofu plan -input=false -var-file=terraform.tfvars
else
    # OpenTofu displays the proposed changes and asks for approval.
    tofu apply -var-file=terraform.tfvars
fi
