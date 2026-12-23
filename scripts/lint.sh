#!/usr/bin/env bash
# Static checks for terraform/, gitops/ and services/backend; stops at the first failure.
set -euo pipefail
cd "$(dirname "$0")/.."

terraform fmt -check -recursive terraform

go -C services/backend vet ./...
unformatted=$(gofmt -l services/backend)
[ -z "$unformatted" ] || { echo "gofmt needed: $unformatted" >&2; exit 1; }

# Own data dirs: a bootstrapped checkout's .terraform records the real S3 backend, which init -backend=false still reads.
TFDATA=$(mktemp -d); trap 'rm -rf "$TFDATA"' EXIT
find terraform -name .terraform -prune -o -name '*.tf' -print | xargs -r -n1 dirname | sort -u | while read -r dir; do
  echo "Validating $dir"
  export TF_DATA_DIR="$TFDATA/${dir//\//_}"
  terraform -chdir="$dir" init -backend=false -input=false >/dev/null
  terraform -chdir="$dir" validate
done

tflint --init --config "$PWD/.tflint.hcl"
tflint --recursive --config "$PWD/.tflint.hcl"

trivy config --exit-code 1 --severity HIGH,CRITICAL terraform

CATALOG='https://raw.githubusercontent.com/datreeio/CRDs-catalog/b47880ea17febcd167ee477066b2dee882a5c37a/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
KDIRS=$(find gitops -name kustomization.yaml -exec dirname {} \; 2>/dev/null | sort || true)
[ -n "$KDIRS" ] || { echo "lint: no kustomizations under gitops/" >&2; exit 1; }
# Same substitution Flux does from cluster-vars, with fake values so typed fields validate.
SUBST=()
while IFS='=' read -r k v; do SUBST+=(-e "s|\${$k}|$v|g"); done < scripts/lint-cluster-vars.env
for dir in $KDIRS; do
  echo "Validating $dir"
  rendered=$(kustomize build "$dir" | sed "${SUBST[@]}")
  ! grep -qF '${' <<<"$rendered" || { echo "lint: unsubstituted \${...} in $dir; add the key to scripts/lint-cluster-vars.env" >&2; exit 1; }
  kubeconform -strict -summary -schema-location default -schema-location "$CATALOG" <<<"$rendered"
done
