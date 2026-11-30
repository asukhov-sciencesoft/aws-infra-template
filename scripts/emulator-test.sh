#!/usr/bin/env bash
# Runs every `terraform test` suite under terraform/ against a throwaway AWS Emulator (ADR-0015).
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${EMULATOR_PORT:-9297}"

if ! docker info >/dev/null 2>&1; then
  echo "emulator-test: Docker is not reachable — start Docker and retry" >&2
  exit 1
fi

VERSION="$(sed -n 's/^ARG EMULATOR_VERSION=//p' scripts/emulator/Dockerfile)"
docker build -q -t "aws-emulator:$VERSION" scripts/emulator >/dev/null

TMP="$(mktemp -d)"
NAME="aws-emulator-test-$$"
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

docker run -d --rm --name "$NAME" --memory=2g --memory-swap=2g --user "$(id -u):$(id -g)" \
  -p "127.0.0.1:$PORT:$PORT" -e HOME="$TMP" -e EMULATOR_TELEMETRY=off -v "$TMP:$TMP" \
  "aws-emulator:$VERSION" -p "$PORT" >/dev/null

DIR="$TMP/.aws/emulator/$PORT"
healthy=false
for _ in $(seq 60); do
  if curl -sf --cacert "$DIR/ca.pem" "https://127.0.0.1:$PORT/__admin/health" >/dev/null 2>&1; then
    healthy=true; break
  fi
  sleep 1
done
if ! $healthy; then
  echo "emulator-test: emulator not healthy after 60s" >&2
  docker logs "$NAME" >&2 || true
  exit 1
fi
echo "emulator $VERSION healthy on 127.0.0.1:$PORT"

unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE \
  AWS_ROLE_ARN AWS_ROLE_SESSION_NAME AWS_WEB_IDENTITY_TOKEN_FILE AWS_CONTAINER_CREDENTIALS_FULL_URI \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_AUTHORIZATION_TOKEN
export AWS_ENDPOINT_URL="https://127.0.0.1:$PORT"
export AWS_SHARED_CREDENTIALS_FILE="$DIR/emulator_credentials" AWS_CONFIG_FILE="$DIR/config" AWS_CA_BUNDLE="$DIR/ca.pem"
export AWS_EC2_METADATA_DISABLED=true AWS_DISABLE_HOST_PREFIX_INJECTION=true AWS_REGION=eu-central-1

[[ "$AWS_ENDPOINT_URL" == https://127.0.0.1:* ]] || { echo "emulator-test: refusing to run, AWS_ENDPOINT_URL is not the local emulator" >&2; exit 1; }

mapfile -t DIRS < <(find terraform -name .terraform -prune -o -path '*/tests/*.tftest.hcl' -print 2>/dev/null \
  | sed 's#/tests/[^/]*$##' | sort -u)
if [ "${#DIRS[@]}" -eq 0 ]; then
  echo "emulator-test: no terraform tests found under terraform/" >&2
  exit 1
fi

results=(); failed=0
for dir in "${DIRS[@]}"; do
  echo "Testing $dir"
  if terraform -chdir="$dir" init -backend=false -input=false && terraform -chdir="$dir" test; then
    results+=("PASS $dir")
  else
    results+=("FAIL $dir"); failed=1
  fi
done
printf '%s\n' "${results[@]}"
exit "$failed"
