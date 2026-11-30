#!/usr/bin/env bash
# Static checks for everything under terraform/; stops at the first failure.
set -euo pipefail
cd "$(dirname "$0")/.."

terraform fmt -check -recursive terraform

find terraform -name .terraform -prune -o -name '*.tf' -print | xargs -r -n1 dirname | sort -u | while read -r dir; do
  echo "Validating $dir"
  terraform -chdir="$dir" init -backend=false -input=false >/dev/null
  terraform -chdir="$dir" validate
done

tflint --init --config "$PWD/.tflint.hcl"
tflint --recursive --config "$PWD/.tflint.hcl"

trivy config --exit-code 1 --severity HIGH,CRITICAL --skip-dirs terraform/emulator-smoke terraform
