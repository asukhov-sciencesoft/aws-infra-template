#!/usr/bin/env bash
# Builds amd64+arm64 images, pushes them to ECR tagged with the short git SHA and writes the tag into the Flux overlays. Stands in for CI until slice 7.
set -euo pipefail
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || { echo "images: commit your changes first" >&2; exit 1; }
TAG=$(git rev-parse --short=12 HEAD)

export TF_DATA_DIR=$PWD/.tfdata/dev-infra
terraform -chdir=terraform/envs/dev/infra init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl >/dev/null
URLS=$(terraform -chdir=terraform/envs/dev/infra output -json ecr_repository_urls)

registry=$(jq -r '.backend | split("/")[0]' <<<"$URLS")
region=$(cut -d. -f4 <<<"$registry")
aws ecr get-login-password --region "$region" | docker login --username AWS --password-stdin "$registry"

# Own builder: multi-platform needs docker-container, and the default builder stays untouched.
docker buildx inspect aws-infra-template >/dev/null 2>&1 || docker buildx create --name aws-infra-template --driver docker-container >/dev/null

for svc in backend frontend; do
  url=$(jq -r --arg s "$svc" '.[$s]' <<<"$URLS")
  if aws ecr describe-images --region "$region" --repository-name "${url#*/}" --image-ids imageTag="$TAG" >/dev/null 2>&1; then
    echo "skip $svc: $TAG exists"
  else
    docker buildx build --builder aws-infra-template --platform linux/amd64,linux/arm64 --push -t "$url:$TAG" "services/$svc"
  fi
  f=gitops/apps/$svc/overlays/dev/kustomization.yaml
  sed -i.bak "s|^\( *newTag:\).*|\1 \"$TAG\"|" "$f" && rm "$f.bak"
done
echo "review and commit the new tags"
