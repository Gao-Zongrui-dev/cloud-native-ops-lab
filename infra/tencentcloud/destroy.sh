#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"

if [[ ! -f terraform.tfstate || ! -f terraform.tfvars ]]; then
    echo "Missing local state or variable file; check the original lab directory and cloud console." >&2
    exit 1
fi

tofu init -input=false
tofu state list

# Keep a private copy until cloud-side release and billing checks are complete.
mkdir -p .private
backup="$(mktemp .private/state.XXXXXXXX.tfstate)"
cp terraform.tfstate "$backup"
echo "State backup: $backup"

tofu destroy -var-file=terraform.tfvars
tofu state list
