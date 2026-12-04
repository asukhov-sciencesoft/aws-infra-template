#!/usr/bin/env bash
# Runs every `terraform test` suite under terraform/ against a throwaway AWS Emulator (ADR-0015).
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${EMULATOR_PORT:-9297}"

FILES=()  # plain read loop: macOS ships bash 3.2
while IFS= read -r f; do FILES+=("$f"); done < <(find terraform -name .terraform -prune -o \( -name '*.tftest.hcl' -o -name '*.tftest.json' \) -print 2>/dev/null | sort)
if [ "${#FILES[@]}" -eq 0 ]; then
  echo "emulator-test: no terraform tests found under terraform/" >&2
  exit 1
fi
# Account guard: every test provider must pin the emulator account, so a leaked real credential fails closed.
# Checks root-level and .tftest.json files too (terraform test loads them); a .json file never matches, so it is refused.
for f in "${FILES[@]}"; do
  if ! grep -qE '^[[:space:]]*allowed_account_ids[[:space:]]*=[[:space:]]*\[[[:space:]]*"000000000000"[[:space:]]*\]' "$f"; then
    echo "emulator-test: $f has no allowed_account_ids = [\"000000000000\"] guard" >&2
    exit 1
  fi
done
DIRS=()
while IFS= read -r d; do DIRS+=("$d"); done < <(printf '%s\n' "${FILES[@]}" | sed -e 's#/[^/]*$##' -e 's#/tests$##' | sort -u)  # dirname, minus a trailing /tests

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

# no --rm: a container that dies at startup must stay around for `docker logs`; cleanup removes it
docker run -d --name "$NAME" --memory=2g --memory-swap=2g --user "$(id -u):$(id -g)" \
  -p "127.0.0.1:$PORT:$PORT" -e HOME="$TMP" -e EMULATOR_TELEMETRY=off -v "$TMP:$TMP" \
  "aws-emulator:$VERSION" -p "$PORT" >/dev/null

DIR="$TMP/.aws/emulator/$PORT"
healthy=false
for _ in $(seq 60); do
  if curl -sf --cacert "$DIR/ca.pem" "https://127.0.0.1:$PORT/__admin/health" >/dev/null 2>&1; then
    healthy=true; break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] || break
  sleep 1
done
if ! $healthy; then
  echo "emulator-test: emulator not healthy (exited, or not up after 60s)" >&2
  docker logs "$NAME" >&2 || true
  exit 1
fi
echo "emulator $VERSION healthy on 127.0.0.1:$PORT"

# Clear every AWS_*/TF_AWS_* variable, not a list: the provider also reads legacy key names,
# per-service AWS_ENDPOINT_URL_* and AWS_IGNORE_CONFIGURED_ENDPOINT_URLS.
# Second safety layer: AWS_CA_BUNDLE below trusts only the emulator's CA, so TLS to real AWS fails.
for v in $(compgen -e | grep -E '^(AWS_|TF_AWS_)' || true); do unset "$v"; done
export AWS_ENDPOINT_URL="https://127.0.0.1:$PORT"
export AWS_SHARED_CREDENTIALS_FILE="$DIR/emulator_credentials" AWS_CONFIG_FILE="$DIR/config" AWS_CA_BUNDLE="$DIR/ca.pem"
export AWS_EC2_METADATA_DISABLED=true AWS_DISABLE_HOST_PREFIX_INJECTION=true AWS_REGION=eu-central-1

# Hide GitHub credentials: the GitHub provider also falls back to `gh auth token`, run through GH_PATH.
unset GITHUB_TOKEN GH_TOKEN GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PEM_FILE
export GH_PATH=false

results=(); failed=0
for dir in "${DIRS[@]}"; do
  echo "Testing $dir"
  # Own data dir: a bootstrapped checkout's .terraform records the real S3 backend, which init -backend=false still reads.
  export TF_DATA_DIR="$DIR/tfdata/${dir//\//_}"
  if terraform -chdir="$dir" init -backend=false -input=false && terraform -chdir="$dir" test; then
    results+=("PASS $dir")
  else
    results+=("FAIL $dir"); failed=1
  fi
done
printf '%s\n' "${results[@]}"
exit "$failed"
