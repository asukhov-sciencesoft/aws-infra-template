# Slice 0: Foundation — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pinned tools, a betterleaks pre-commit hook, `make lint` / `make test` (Terraform against a pinned AWS Emulator in Docker), a throwaway smoke test, and a GitHub Actions workflow, published as the public repo `asukhov-sciencesoft/aws-infra-template`.

**Architecture:**
- **mise** pins every tool in `mise.toml` + `mise.lock` ([ADR-0018](../../adr/0018-mise-and-renovate.md)). Its `postinstall` hook switches on `.githooks/`. `git`, `make`, `curl` and Docker come from the host.
- **The Makefile** targets call bash scripts in `scripts/`.
- **`scripts/emulator-test.sh`** builds and starts the emulator container in a temporary `$HOME`, points the AWS SDK at it, and runs every `terraform test` it finds.
- **CI** installs the same locked tools with `jdx/mise-action` and runs the same `make` targets.

**Tech Stack:** mise 2026.11.16, Terraform 1.17, tflint 0.66 + tflint-ruleset-aws 0.50.0, trivy 0.76, betterleaks 1.10.1, AWS Emulator 1.0.888 (in Docker), GitHub Actions.

**Spec:** [`docs/superpowers/specs/2026-11-30-slice-0-foundation-design.md`](../specs/2026-11-30-slice-0-foundation-design.md)

## Global Constraints

**Git and GitHub**
- **Branch:** `master`. Never rename it, and never create `main`.
- **Commit identity, repo-local only:**
  - `user.name` = `Alexander Sukhovetchenko`
  - `user.email` = `191266608+asukhov-sciencesoft@users.noreply.github.com`
- **Pushing:** the global git config already uses `gh auth git-credential` for `https://github.com`, and the active `gh` account is `asukhov-sciencesoft`. Use HTTPS remotes only.
- **Publishing:** nothing is pushed and no GitHub repo is created until the user gives an explicit go-ahead in Task 6.
- **Never committed:** `.claude/`, and never a fake secret, not even a deleted one.

**No real AWS**
- Nothing touches real AWS. No step needs AWS credentials.

**Tools (mise)**
- Exact pins in `mise.toml`: `terraform = "1.17.2"`, `tflint = "0.66.0"`, `trivy = "0.76.2"`, `betterleaks = "1.10.1"`, `jq = "1.8.2"`.
- `[settings] lockfile = true`; `mise.lock` covers `linux-x64,linux-arm64,macos-x64,macos-arm64`.
- `min_version` = the mise version the build runs with.
- No account and no token are needed. If GitHub's anonymous rate limit is hit locally, `MISE_GITHUB_TOKEN` or an existing `gh` login fixes it.
- Commands below run tools through `mise exec --`. With mise's shell activation, the prefix can be dropped.

**Emulator**
- Version `1.0.888`:
  - `versions.json` lists it as `1.0.888.1`, but the package filename drops the trailing `.1`.
  - Package URL: `https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-1.0.888-1-<x86_64|aarch64>.rpm`. Both architectures return HTTP 200.
- Run settings:
  - default port `9297`, overridable with `EMULATOR_PORT`
  - published on `127.0.0.1` only
  - `--memory=2g --memory-swap=2g`
  - `EMULATOR_TELEMETRY=off`
  - region `eu-central-1`
  - the emulator reports account `000000000000`

**Terraform**
- `required_version = ">= 1.10"`; AWS provider `hashicorp/aws` `~> 6.74`.

**Pinned actions**
- `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`
- `jdx/mise-action@3277a0f272901982804abc53abd93520db809be4 # v5.4.0`, with input `version: 2026.11.16`

**betterleaks**
- Never pass `--validation`.

**Scripts**
- bash with `set -euo pipefail`.
- Every path quoted.
- Each script `cd`s to the repo root first (`cd "$(dirname "$0")/.."`).
- Directory searches always prune `.terraform/`.

## Review Focus

1. **Real AWS credentials in the caller's shell** must have no effect on `make test`. That covers `AWS_PROFILE`, keys, and the web-identity or container-credential variables CI will have from slice 1 on. Test: Task 3, Step 6.
2. **Downloaded modules' own test files** under `.terraform/` must never be picked up as our tests, nor validated as our code. Tests: Task 2, Step 5 and Task 4, Step 4.
3. **An interrupted or failed run** (Ctrl+C, a failing test) leaves no emulator container and no temporary directory behind. Tests: Task 2, Step 4 and Task 3, Step 7.
4. **Docker not running or unreachable** fails fast with a message naming Docker. It must not hang or fail with a confusing `curl` error. Test: Task 2, Step 6.
5. **Port 9297 already taken** (a developer running their own emulator): `EMULATOR_PORT` works as the override. Test: Task 3, Step 8.

---

### Task 1: Repo identity, mise config, pre-commit hook, first commit

**Files:**
- Create: `.gitignore`, `mise.toml`, `mise.lock`, `.githooks/pre-commit`
- Modify: `docs/adr/0017-betterleaks-secret-scanning.md` (lines 17 and 24: `--validate` becomes `--validation`)

**Interfaces:**
- Produces:
  - through `mise exec --` (or shell activation): `terraform`, `tflint`, `trivy`, `betterleaks`, `jq` on `PATH`; `make`, `curl` from the host
  - `git config core.hooksPath` = `.githooks`

- [ ] **Step 1: Set the repo-local identity**

Run: `git config user.name "Alexander Sukhovetchenko" && git config user.email "191266608+asukhov-sciencesoft@users.noreply.github.com" && git config --local --get user.email`
Expected: `191266608+asukhov-sciencesoft@users.noreply.github.com`

- [ ] **Step 2: Write the failing hook check** (a one-off; it is never committed)

Save as `$SCRATCH/hook-check.sh`, where `$SCRATCH` is the session's scratchpad directory. It must:
- create a throwaway repo with `mktemp -d` and `git init`
- write a file containing a generated GitHub token: `ghp_` followed by 36 random `[A-Za-z0-9]` characters from `/dev/urandom`
- `git add` it, then run `git -c core.hooksPath="$REPO/.githooks" commit -m leak` inside the throwaway repo
- print `HOOK BLOCKED` if the commit failed, or `HOOK MISSED` and exit 1 if it succeeded
- delete the throwaway repo either way

Run: `bash "$SCRATCH/hook-check.sh"`
Expected: `HOOK MISSED`, because no hook exists yet.

- [ ] **Step 3: Create the mise config**

- Install mise on the host if it's missing (any method; on this NixOS box, `nix profile install nixpkgs#mise` or the system config).
- Write `mise.toml` with `min_version`, the `[tools]` pins and `[settings] lockfile = true` from Global Constraints, plus:
  ```toml
  [hooks]
  postinstall = "git -C '{{config_root}}' config core.hooksPath .githooks"
  ```
- Run `mise lock --platform linux-x64,linux-arm64,macos-x64,macos-arm64`, then `mise install --locked`.

Run: `git config --unset core.hooksPath; mise install --locked && mise exec -- sh -c 'terraform version | head -1; betterleaks version; tflint --version | head -1; trivy --version | head -1; git config core.hooksPath'`
Expected: Terraform v1.17.2, 1.10.1, TFLint 0.66.0, Version 0.76.2, `.githooks`. Also check `grep -c 'platforms\.' mise.lock` shows entries for all four platforms per tool.

- [ ] **Step 4: Implement `.githooks/pre-commit`** (executable)

- If `betterleaks` isn't on `PATH`, try `mise which betterleaks` (so the hook works without shell activation). If that fails too: print `pre-commit: betterleaks not found — run 'mise install' first (or commit with --no-verify on purpose)` to stderr and exit 1.
- Otherwise run that betterleaks:
  `exec "$BETTERLEAKS" git --pre-commit --staged --no-banner --redact --verbose`.

- [ ] **Step 5: Run the hook checks**

- Run: `mise exec -- bash "$SCRATCH/hook-check.sh"`
  Expected: `HOOK BLOCKED`, with the redacted finding in the output.
- Run: `PATH=/nonexistent "$(command -v bash)" .githooks/pre-commit; echo "exit=$?"`
  Expected: the "betterleaks not found" message and `exit=1`.

- [ ] **Step 6: `.gitignore` and the ADR fix**

`.gitignore` gets:
- `.claude/`
- `.terraform/`
- `*.tfstate`, `*.tfstate.*`, `*.tfplan`
- `terraform/emulator-smoke/.terraform.lock.hcl`
- `.superpowers/` (executor scratch)
- `mise.local.toml`, `mise.local.lock`

In ADR-0017, replace both `--validate` with `--validation`.

Run: `git status --short --ignored | grep -E '^!! \.claude/'`
Expected: `!! .claude/`

- [ ] **Step 7: First commit, through the hook**

```bash
git add .gitignore mise.toml mise.lock .githooks docs && mise exec -- git commit -m "chore: mise tools, betterleaks pre-commit hook, design docs"
git log --format='%an <%ae>' | sort -u
```
Expected:
- the commit succeeds (the hook ran clean)
- exactly one identity: `Alexander Sukhovetchenko <191266608+asukhov-sciencesoft@users.noreply.github.com>`

---

### Task 2: Emulator image and test runner

**Files:**
- Create: `scripts/emulator/Dockerfile`, `scripts/emulator-test.sh` (executable), `Makefile`

**Interfaces:**
- Consumes: the mise tools from Task 1.
- Produces:
  - `make test` runs `scripts/emulator-test.sh`, which takes no arguments.
  - Env inputs: `EMULATOR_PORT` (default `9297`).
  - Exit 0 only if every test directory passes.
  - Prints `Testing <dir>` per directory, and a final summary line `PASS <dir>` / `FAIL <dir>` per directory.
  - Test directories are the parents of `terraform/**/tests/*.tftest.hcl`, with `.terraform/` pruned.

- [ ] **Step 1: Write `scripts/emulator/Dockerfile`**

Use AWS's documented Dockerfile with the version pinned and the architecture chosen at build time. This is exact copy, apart from how the package is downloaded:

```dockerfile
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
ARG EMULATOR_VERSION=1.0.888
ARG TARGETARCH
# Download https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-${EMULATOR_VERSION}-1-${ARCH}.rpm
# where ARCH = x86_64 for TARGETARCH=amd64, aarch64 for arm64; install with rpm -i, delete the rpm, then:
#   mkdir -p /home/emulator && chown 1000 /home/emulator
USER 1000
ENV HOME=/home/emulator EMULATOR_BIND_ADDRESS=0.0.0.0
ENTRYPOINT ["aws-emulator"]
```

Run: `docker build -t aws-emulator:1.0.888 scripts/emulator && docker run --rm --entrypoint rpm aws-emulator:1.0.888 -q aws-emulator`
Expected: `aws-emulator-1.0.888-1.x86_64` on an x86_64 host.

- [ ] **Step 2: Write the failing check**

Run: `mise exec -- make test; echo "exit=$?"`
Expected: `make: *** No rule to make target 'test'`

- [ ] **Step 3: Implement `scripts/emulator-test.sh` and `Makefile`**

**Makefile:** `.PHONY: lint test`. The `test` target runs `scripts/emulator-test.sh`. (`lint` arrives in Task 4.)

**Script, in this order:**
1. **Docker check:** if `docker info` fails, print `emulator-test: Docker is not reachable — start Docker and retry` and exit 1.
2. **Version and image:**
   - Read `VERSION` from the Dockerfile's `ARG EMULATOR_VERSION=` line.
   - `docker build -q -t "aws-emulator:$VERSION" scripts/emulator`.
3. **Temporary home and cleanup:**
   - `TMP=$(mktemp -d)`.
   - `trap cleanup EXIT` and `trap 'exit 130' INT TERM`. The signal trap must exit, which then runs the EXIT trap. `cleanup` does `docker rm -f "$NAME" >/dev/null 2>&1 || true; rm -rf "$TMP"`.
   - `NAME="aws-emulator-test-$$"`.
4. **Start the container**, detached, with:
   - `--rm --name "$NAME" --memory=2g --memory-swap=2g --user "$(id -u):$(id -g)"`
   - `-p "127.0.0.1:$PORT:$PORT" -e HOME="$TMP" -e EMULATOR_TELEMETRY=off -v "$TMP:$TMP"`
   - `"aws-emulator:$VERSION" -p "$PORT"`
5. **Wait for health:**
   - Poll `curl -sf --cacert "$TMP/.aws/emulator/$PORT/ca.pem" "https://127.0.0.1:$PORT/__admin/health"` once per second for 60 s.
   - On timeout: print `docker logs "$NAME"` and exit 1.
   - On success: print `emulator $VERSION healthy on 127.0.0.1:$PORT`.
6. **Clear real credentials:** `unset` `AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE AWS_ROLE_ARN AWS_ROLE_SESSION_NAME AWS_WEB_IDENTITY_TOKEN_FILE AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_AUTHORIZATION_TOKEN`.
7. **Export the emulator variables:**
   - `AWS_ENDPOINT_URL=https://127.0.0.1:$PORT`
   - `AWS_SHARED_CREDENTIALS_FILE`, `AWS_CONFIG_FILE` and `AWS_CA_BUNDLE`, pointing at `emulator_credentials`, `config` and `ca.pem` under `$TMP/.aws/emulator/$PORT/`
   - `AWS_EC2_METADATA_DISABLED=true`, `AWS_DISABLE_HOST_PREFIX_INJECTION=true`, `AWS_REGION=eu-central-1`
8. **Guard:** `[[ "$AWS_ENDPOINT_URL" == https://127.0.0.1:* ]] || { echo "emulator-test: refusing to run, AWS_ENDPOINT_URL is not the local emulator" >&2; exit 1; }`
9. **Find test directories:**
   - `find terraform -name .terraform -prune -o -path '*/tests/*.tftest.hcl' -print`, then take the parent of `tests/` and de-duplicate.
   - If there are none: print `emulator-test: no terraform tests found under terraform/` and exit 1.
10. **Run each directory:**
    - Print `Testing <dir>`.
    - Run `terraform -chdir="$dir" init -backend=false -input=false` and `terraform -chdir="$dir" test`.
    - Record PASS or FAIL, then continue to the next directory.
    - Print the summary and exit 1 if any directory failed.

- [ ] **Step 4: Run the check: plumbing works, and a run with no tests fails and cleans up**

Run: `T=$(mktemp -d); TMPDIR="$T" mise exec -- make test; echo "exit=$?"; docker ps -a --filter name=aws-emulator-test- -q | wc -l; ls -A "$T" | wc -l; rmdir "$T"`
Expected:
- `emulator 1.0.888 healthy on 127.0.0.1:9297`, then `no terraform tests found under terraform/`, then `exit=1`
- container count `0`
- `0` entries left in `$T`

- [ ] **Step 5: Downloaded-module test files are ignored**

Run: `mkdir -p terraform/x/.terraform/modules/m/tests && touch terraform/x/.terraform/modules/m/tests/decoy.tftest.hcl && mise exec -- make test; echo "exit=$?"; rm -rf terraform/x`
Expected: still `no terraform tests found under terraform/` and `exit=1`.

- [ ] **Step 6: An unreachable Docker fails fast**

Run: `DOCKER_HOST=unix:///nonexistent.sock mise exec -- make test; echo "exit=$?"`
Expected: `Docker is not reachable` within a few seconds, and `exit=1`.

- [ ] **Step 7: Commit**

```bash
git add Makefile scripts/
git commit -m "feat: emulator test runner (pinned AWS Emulator 1.0.888 in Docker)"
```

---

### Task 3: Smoke test against the emulator

**Files:**
- Create: `terraform/emulator-smoke/main.tf`, `terraform/emulator-smoke/tests/smoke.tftest.hcl`
- Modify: `docs/adr/0015-aws-emulator-tests.md` (Consequences: add a "Known gaps at 1.0.888" bullet, only if there are gaps)

**Interfaces:**
- Consumes: `make test` from Task 2.
- Produces: resource addresses that the test file asserts on. All named resources are prefixed `smoke-`.

  | Address | Notes |
  |---|---|
  | `aws_vpc.this` | |
  | `aws_subnet.a`, `aws_subnet.b` | AZs `eu-central-1a` and `eu-central-1b` |
  | `aws_security_group.this` | |
  | `aws_iam_role.cluster`, `aws_iam_role.node` | |
  | `aws_s3_bucket.this` | |
  | `aws_ecr_repository.this` | |
  | `aws_sns_topic.this` | |
  | `aws_secretsmanager_secret.this`, `aws_secretsmanager_secret_version.this` | |
  | `aws_cloudwatch_metric_alarm.this`, `aws_cloudwatch_log_group.this` | |
  | `aws_db_subnet_group.this` | |
  | `aws_elasticache_subnet_group.this` | |
  | `aws_lb.this` | internal, `network` |
  | `aws_lb_target_group.this` | TCP 80, `target_type = "ip"` |
  | `aws_eks_cluster.this` | Auto Mode: `compute_config.enabled = true` with node pools `general-purpose` and `system`; `kubernetes_network_config.elastic_load_balancing.enabled = true`; `storage_config.block_storage.enabled = true`; `bootstrap_self_managed_addons = false`; `access_config.authentication_mode = "API"` |
  | `aws_budgets_budget.this` | |
  | `data.aws_caller_identity.current` | |

- [ ] **Step 1: Write the failing test `tests/smoke.tftest.hcl`**

```hcl
provider "aws" {
  region            = "eu-central-1"
  s3_use_path_style = true
  # no endpoints {} block: the provider must reach the emulator via AWS_ENDPOINT_URL alone
}

run "smoke" {
  command = apply

  assert {
    condition     = data.aws_caller_identity.current.account_id == "000000000000"
    error_message = "Not talking to the emulator (account is not 000000000000)."
  }
  # One assert per resource: its id/arn is non-empty.
  # One assert per regional ARN — vpc, ecr, sns, secret, alarm, log group, db subnet group,
  # elasticache subnet group, lb, target group, eks cluster — that strcontains(arn, ":eu-central-1:").
}
```

`main.tf` holds only the `terraform {}` block (versions from Global Constraints).
Run: `mise exec -- make test`
Expected: FAIL, with "Reference to undeclared resource" for `data.aws_caller_identity.current`.

- [ ] **Step 2: Implement `main.tf`** with the resources in the Interfaces table. Use the smallest arguments that make each one valid.

- [ ] **Step 3: Run until green, and record gaps**

Run: `mise exec -- make test`
Expected: `PASS terraform/emulator-smoke`.

**For each resource the emulator rejects:**
1. Make sure it's an emulator gap rather than our mistake: the same arguments would be valid on AWS.
2. Look it up in `aws/aws-emulator` under `issues/things-that-do-not-work/` (`gh api repos/aws/aws-emulator/contents/issues/things-that-do-not-work`).
3. Comment the resource and its asserts out, with `# emulator gap at 1.0.888: <issue link or "no upstream issue yet">`.
4. Note it for ADR-0015 and for the go-ahead message in Task 6.

**Also:**
- **ARNs without the region:** if region asserts fail because the emulator leaves the region out of ARNs, that's a gap too; record it the same way.
- **Endpoint overrides:** an `endpoints {}` override is **never** the fix.

- [ ] **Step 4: Prove cleanup after a failing test**

- Temporarily flip the account assert to `!= "000000000000"`.
- Run: `mise exec -- make test; echo "exit=$?"; docker ps -a --filter name=aws-emulator-test- -q | wc -l`
- Then revert the assert.

Expected: `FAIL terraform/emulator-smoke`, `exit=1`, `0` containers.

- [ ] **Step 5: Record gaps in ADR-0015** (skip if none). Under Consequences, add one bullet listing each gap and its link.

- [ ] **Step 6: Real credentials in the shell have no effect**

Run: `AWS_PROFILE=does-not-exist AWS_ACCESS_KEY_ID=AKIAFAKEFAKEFAKEFAKE AWS_SECRET_ACCESS_KEY=fake AWS_WEB_IDENTITY_TOKEN_FILE=/nonexistent AWS_ROLE_ARN=arn:aws:iam::111111111111:role/x mise exec -- make test; echo "exit=$?"`
Expected: `PASS terraform/emulator-smoke`, `exit=0`.

- [ ] **Step 7: An interrupted run cleans up**

Run: `mise exec -- timeout -s INT 25 scripts/emulator-test.sh; echo "exit=$?"; docker ps -a --filter name=aws-emulator-test- -q | wc -l`
Expected:
- a non-zero exit (`130`, or `124` from `timeout`)
- `0` containers

Bash runs the INT trap only after the running `terraform` command returns, so the command may take until the end of that terraform step.

- [ ] **Step 8: Port override**

Run: `EMULATOR_PORT=9311 mise exec -- make test; echo "exit=$?"`
Expected: `emulator 1.0.888 healthy on 127.0.0.1:9311`, `PASS`, `exit=0`.

- [ ] **Step 9: Commit**

```bash
git add terraform/emulator-smoke docs/adr/0015-aws-emulator-tests.md
git commit -m "test: emulator smoke test for every AWS service the template uses"
```

---

### Task 4: Lint

**Files:**
- Create: `.tflint.hcl`, `scripts/lint.sh` (executable)
- Modify: `Makefile` (add a `lint` target that runs `scripts/lint.sh`)

**Interfaces:**
- Consumes: the Terraform code under `terraform/`.
- Produces: `make lint`, which takes no arguments and exits 0 only if every check passes. CI also uses it, with `GITHUB_TOKEN` set.

- [ ] **Step 1: Write the failing check**

Run: `mise exec -- make lint; echo "exit=$?"`
Expected: `No rule to make target 'lint'`.

- [ ] **Step 2: Implement `.tflint.hcl`, `scripts/lint.sh` and the `lint` target**

`.tflint.hcl`:

```hcl
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
```

`scripts/lint.sh` runs these in order and stops at the first failure:
1. `terraform fmt -check -recursive terraform`
2. For every directory under `terraform/` that holds a `*.tf` file (with `.terraform/` pruned): `terraform -chdir="$dir" init -backend=false -input=false` and `terraform -chdir="$dir" validate`.
3. `tflint --init --config "$PWD/.tflint.hcl"`, then `tflint --recursive --config "$PWD/.tflint.hcl"`.
4. `trivy config --exit-code 1 --severity HIGH,CRITICAL --skip-dirs terraform/emulator-smoke terraform`

- [ ] **Step 3: Run it green**

Run: `mise exec -- make lint; echo "exit=$?"`
Expected: `exit=0`. Fix any tflint findings in `main.tf` (typically `required_version` or provider version constraints).

- [ ] **Step 4: Failure paths**

- Formatting: `printf 'resource "aws_sns_topic" "x" {\nname="x"\n}\n' > terraform/emulator-smoke/zz.tf; mise exec -- make lint; echo "exit=$?"; rm terraform/emulator-smoke/zz.tf`
  Expected: the fmt check names `zz.tf`, and `exit=1`.
- Pruning: `mkdir -p terraform/emulator-smoke/.terraform/modules/m && echo 'this is not hcl {' > terraform/emulator-smoke/.terraform/modules/m/bad.tf; mise exec -- make lint; echo "exit=$?"; rm -rf terraform/emulator-smoke/.terraform/modules/m`
  Expected: `exit=0`, because `.terraform/` is pruned.

- [ ] **Step 5: Commit**

```bash
git add .tflint.hcl scripts/lint.sh Makefile
git commit -m "feat: make lint (fmt, validate, tflint, trivy config)"
```

---

### Task 5: CI workflow

**Files:**
- Create: `.github/workflows/checks.yml`

**Interfaces:**
- Consumes: `make lint`, `make test`, and the pinned actions from Global Constraints.
- Produces: three check names that slice 1's ruleset will require: `secrets`, `lint`, `emulator-test`.

- [ ] **Step 1: Write the failing check**

Run: `nix run nixpkgs#actionlint -- .github/workflows/checks.yml; echo "exit=$?"`
Expected: a "no such file" error and a non-zero exit.

- [ ] **Step 2: Implement `checks.yml`**

**Workflow settings:**
- `name: checks`
- `on: pull_request` and `push` with `branches: [master]`
- top-level `permissions: contents: read`
- `concurrency`: group `checks-${{ github.event.pull_request.number || github.ref }}`, with `cancel-in-progress: ${{ github.event_name == 'pull_request' }}`

**Every job:**
- `runs-on: ubuntu-24.04`
- steps: checkout with `persist-credentials: false`, then `jdx/mise-action` with `version: 2026.11.16` (it runs `mise install --locked`), then a `run:` step
- pinned SHAs from Global Constraints

**The three jobs:**
- **`secrets`** (`timeout-minutes: 10`): checkout with `fetch-depth: 0`. Step `env`:
  - `EVENT: ${{ github.event_name }}`
  - `BASE: ${{ github.event.pull_request.base.sha }}`
  - `HEAD: ${{ github.event.pull_request.head.sha }}`
  - `BEFORE: ${{ github.event.before }}`
  - `AFTER: ${{ github.sha }}`

  The `run:` step must be exactly this logic:
  ```bash
  if [ "$EVENT" = pull_request ]; then range="$BASE..$HEAD"
  elif [ "$BEFORE" = 0000000000000000000000000000000000000000 ]; then range="$AFTER"   # first push: whole history
  else range="$BEFORE..$AFTER"; fi
  betterleaks git --no-banner --redact --verbose --log-opts="$range" .
  ```
- **`lint`** (`timeout-minutes: 15`): `env: GITHUB_TOKEN: ${{ github.token }}`; `run: make lint`.
- **`emulator-test`** (`timeout-minutes: 30`): `run: make test`.

- [ ] **Step 3: Run it green**

- Run: `nix run nixpkgs#actionlint -- .github/workflows/checks.yml; echo "exit=$?"`
  Expected: no findings, `exit=0`.
- Run the `secrets` logic locally for both of its branches:
  - `EVENT=push BEFORE=0000000000000000000000000000000000000000 AFTER=$(git rev-parse HEAD)`
  - `EVENT=pull_request BASE=$(git rev-list --max-parents=0 HEAD) HEAD=$(git rev-parse HEAD)`

  Each run goes through `mise exec -- bash -c '<the logic above>'`.
  Expected: both exit 0, with no leaks found.

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/checks.yml
git commit -m "ci: secrets, lint and emulator-test checks on PRs and pushes to master"
```

---

### Task 6: Publish and prove CI

**Files:**
- Create: `README.md` (on a branch, via a PR)
- Modify: `docs/design.md` ("Verify first" table) and the spec's status line, both in the same PR

**Interfaces:**
- Consumes: all earlier commits on `master`.

- [ ] **Step 1: Pre-flight**

Run:
```bash
git status --short                                  # expect: empty
git log --format='%an <%ae>' | sort -u              # expect: only the no-reply identity
mise exec -- betterleaks git --no-banner --redact .   # expect: no leaks found
git ls-files | grep -E '^\.claude/|tfstate|\.terraform/'  # expect: no output
```

- [ ] **Step 2: STOP and get the user's go-ahead.** Send one message with:
  - the list of files that will become public (`git ls-files`)
  - any emulator gaps from Task 3
  - the plan: create the repo, push `master`, open the README PR, and fast-forward `master` to it once green
  - a suggestion: turn on "Keep my email addresses private" and "Block command line pushes that expose my email" in the work account's GitHub email settings

  Wait for an explicit yes.

- [ ] **Step 3: Create the repo and push**

```bash
gh repo create asukhov-sciencesoft/aws-infra-template --public --description "AWS EKS + Flux + Terraform template (v1 in progress)"
git remote add origin https://github.com/asukhov-sciencesoft/aws-infra-template.git
git push -u origin master
```

- Run: `gh run watch "$(gh run list --branch master --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status`. Wait until `gh run list` shows the run first; it can take a few seconds to appear.
  Expected: `secrets`, `lint` and `emulator-test` all succeed. The `secrets` job took the first-push, whole-history branch.
- Run: `gh repo view asukhov-sciencesoft/aws-infra-template --json defaultBranchRef,visibility --jq '.defaultBranchRef.name + " " + .visibility'`
  Expected: `master PUBLIC`

- [ ] **Step 4: README and design table through a PR**

- **Branch:** `docs/readme`.
- **`README.md`** (copy fixed by the spec):
  - a title
  - one paragraph: a production-grade AWS starting point for a small frontend + backend + PostgreSQL project, with EKS, Flux and Terraform
  - the status line `v1 in progress — see docs/design.md`
  - prerequisites: mise, Docker, `make`
  - quick start: `mise install`, then `mise exec -- make test`
- **`docs/design.md` "Verify first" table:**
  - row 1 (provider honours `AWS_ENDPOINT_URL`): `Answered in slice 0`, plus the gaps if any
  - row 6 (betterleaks staged scan and `jdx/mise-action`): `Answered in slice 0`
- **The spec's status line:** `Implemented 2026-MM-DD`, with the actual date.

Then:
```bash
git push -u origin docs/readme
gh pr create --base master --title "docs: README and slice 0 verification results" --body "<what changed; any emulator gaps>"
gh pr checks --watch --fail-fast
```
Expected: the three checks pass on the PR.

- [ ] **Step 5: Fast-forward `master`, and confirm it's green**

Merge locally by fast-forward rather than with GitHub's merge button. A merge or squash commit created on GitHub can carry the account's primary email; a fast-forward keeps only our no-reply commits. GitHub marks the PR as merged automatically.

```bash
git checkout master && git merge --ff-only docs/readme && git push origin master
git push origin --delete docs/readme
gh pr view docs/readme --json state --jq .state     # expect: MERGED
gh run watch "$(gh run list --branch master --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
```
Expected: the push run on `master` succeeds, and the `secrets` job took the `before..after` branch.

- [ ] **Step 6: Fresh-clone check** ("Done when" #1)

```bash
D=$(mktemp -d) && git clone https://github.com/asukhov-sciencesoft/aws-infra-template.git "$D/r" && cd "$D/r"
mise install --locked && mise exec -- sh -c 'terraform version | head -1; betterleaks version; git config core.hooksPath'
cd - && rm -rf "$D"
```
Expected: the Terraform and betterleaks versions match `mise.lock`, the last line prints `.githooks`, and nothing asked for a login or token.
