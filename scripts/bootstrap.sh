#!/usr/bin/env bash
# Applies terraform/bootstrap. Run by an admin, once per account, with AWS admin
# credentials (e.g. an `aws login` profile in AWS_PROFILE) and a `gh` login.
# If the provider can't read the `aws login` credentials, run first:
#   eval "$(aws configure export-credentials --format env)"
# First run in an account: FIRST_RUN=1 make bootstrap. Afterwards: make bootstrap.
set -Eeuo pipefail  # -E: the ERR trap must fire inside tf()
cd "$(dirname "$0")/.."

D=terraform/bootstrap
tf() { terraform -chdir="$D" "$@"; }

# Stale override would silently force the local backend.
rm -f "$D/backend_override.tf"

if [ ! -f "$D/account.auto.tfvars" ]; then
  echo 'bootstrap: create terraform/bootstrap/account.auto.tfvars containing aws_account_id = "<12 digits>"' >&2
  exit 1
fi

trap 'echo "bootstrap: stopped; local state (if any) is kept in terraform/bootstrap/terraform.tfstate. Fix the problem and re-run make bootstrap." >&2' ERR

# A leftover local state file means an unfinished first run: resume it.
if [ "${FIRST_RUN:-}" = 1 ] || [ -f "$D/terraform.tfstate" ]; then
  # Single-line form is invalid HCL (a block with a nested block).
  printf 'terraform {\n  backend "local" {}\n}\n' > "$D/backend_override.tf"
  # -reconfigure: .terraform may already record the s3 backend (migrate done, check failed); local state wins here.
  tf init -input=false -reconfigure
  tf apply
  rm "$D/backend_override.tf"
  tf init -input=false -migrate-state -force-copy -backend-config=backend.hcl
  # Delete local state only once the bucket copy is confirmed non-empty.
  [ -n "$(tf state list)" ]
  rm -f "$D/terraform.tfstate" "$D/terraform.tfstate.backup"
else
  tf init -input=false -reconfigure -backend-config=backend.hcl
  tf apply
fi
