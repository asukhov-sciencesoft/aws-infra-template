# Slice 0: Foundation — design

**Status:** Implemented 2026-11-30. Approved by the user, 2026-11-30; revised the same day to use mise instead of Flox ([ADR-0018](../../adr/0018-mise-and-renovate.md)). Part of the v1 build described in [`docs/design.md`](../../design.md).

## Why

Every later slice depends on three things being in place first:
- the same tool versions on every laptop and in CI
- a secret check before anything is committed to a **public** repository
- a way to test Terraform without AWS credentials or cost

Slice 0 builds those, and it settles one assumption from the design's "Verify first" list before any module depends on it: **does the Terraform AWS provider reach the AWS Emulator for every service we'll use?** Nothing in this slice touches real AWS.

## Goals

1. **Tools:** `mise install` installs the pinned tools and switches on the betterleaks pre-commit hook ([ADR-0018](../../adr/0018-mise-and-renovate.md)). No account with any vendor is needed.
2. **Hook:** it blocks a commit whose staged changes contain a secret.
3. **`make lint`:** runs the Terraform static checks.
4. **`make test`:**
   - builds a pinned AWS Emulator image
   - runs it in Docker
   - runs every `terraform test` in the repo against it
   - tears it down
5. **Throwaway smoke test:** a small config creates one resource in each AWS service the template will use, in `eu-central-1`, against the emulator.
6. **GitHub Actions workflow:** on every pull request and every push to `master`, it runs three checks:
   - the betterleaks scan of the new commits
   - `make lint`
   - `make test`
7. **Repository:** the public repo `asukhov-sciencesoft/aws-infra-template` exists with `master` as its default branch, and the checks pass there.

## Non-goals

- **Anything on real AWS:** no credentials, no bootstrap, no plan or apply workflows. These start in slice 1.
- **The ruleset on `master`** that makes the checks required. That's slice 1, through Terraform's GitHub provider ([ADR-0008](../../adr/0008-protected-master-and-image-tag-commits.md)).
- **Renovate**, including tool bumps in `mise.toml`. Slice 7.
- **Kubernetes, Go and image tooling** (`kubeconform`, `kustomize`, `flux`, `kubectl`, `go`). Each joins `mise.toml` in the slice that first uses it.
- **The full README.** Slice 8.

## Anti-goals

Slice 0 counts as a failure, even if every check is green, when any of these happens:

- **A test reaches real AWS.** The test script must never run Terraform unless it points at the emulator, and it must clear any real AWS credentials from its environment first.
- **A check passes without testing anything.** `make test` fails if it finds no Terraform test files. The hook fails, rather than passing, when betterleaks isn't installed.
- **A secret lands in the public repo.** That includes fake test secrets: the hook is proven locally, never by pushing a fake secret.
- **The hook is slow enough that people bypass it.** It scans only staged changes.

## Constraints and facts (checked 2026-11-29/30)

- **Workstation:** NixOS, Docker 29. mise isn't installed yet; nixpkgs has 2026.10.17, and the latest release is 2026.11.16.
- **mise registry:** an anonymous `mise latest` (no token, no login) resolves `terraform` 1.17.2, `tflint` 0.66.0, `trivy` 0.76.2, `betterleaks` 1.10.1 and `jq` 1.8.2, all through aqua from upstream releases.
- **mise behaviour:**
  - `mise.lock` holds exact versions plus per-platform URLs and checksums. `mise lock --platform …` adds platforms, and `mise install --locked` refuses a tool without a lock entry.
  - A `[hooks] postinstall` command runs on every `mise install`, even when nothing new is installed, and doesn't need shell activation.
  - `mise install` and `mise exec` trust the repo's config automatically when run in a terminal.
  - `make`, `curl` and `git` aren't in mise's registry. They come from the host.
- **mise's GitHub Action:** `jdx/mise-action` v5.4.0. With a committed `mise.lock` it runs `mise install --locked`, puts the tools on `PATH` for later steps, and takes a `version` input that pins mise itself.
- **betterleaks v1.10.1:**
  - Staged scan for the hook: `betterleaks git --pre-commit --staged`.
  - Range scan for CI: `betterleaks git --log-opts="<from>..<to>"`.
  - The ignore file is `.betterleaksignore` at the repo root.
  - Validation against provider APIs is the `--validation` flag and is off by default. ADR-0017 wrongly calls it `--validate`; fix that in this slice.
  - v1.10.1 **can't scan container images**; that's v2. This doesn't affect slice 0, but ADR-0014's image-scan check needs a new decision before slice 7.
- **AWS Emulator:**
  - **No published image.** The documented Dockerfile is Amazon Linux 2023 plus the emulator `.rpm`. Pinned packages live at `https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-<version>-1-x86_64.rpm`, and the list of versions is at `…/LTS/versions.json`.
  - **Version numbers:** the versions file uses `1.0.NNN.1`, while GitHub release tags look like `v1.0.824`.
  - **Startup files:** on start it writes per-run credentials, an SDK `config` file and `ca.pem` under `$HOME/.aws/emulator/<port>/`. Requests must be signed with SigV4. It acts as account `000000000000`.
  - **Health check:** `https://127.0.0.1:<port>/__admin/health` returns `ok`.
  - **Region:** it accepts any region but doesn't separate resources by region, so the tests use one region.
  - **Running it:** publish the port on `127.0.0.1` only, give the container `--memory=2g --memory-swap=2g`, use `--user "$(id -u):$(id -g)"` on Linux, and set `EMULATOR_TELEMETRY=off`.
  - **S3 needs path-style addressing.**
  - **Variables the SDK needs:**
    - `AWS_ENDPOINT_URL`, `AWS_SHARED_CREDENTIALS_FILE`, `AWS_CONFIG_FILE`, `AWS_CA_BUNDLE`
    - `AWS_EC2_METADATA_DISABLED=true`, `AWS_DISABLE_HOST_PREFIX_INJECTION=true`
    - `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` and `AWS_PROFILE` unset
- **The emulator image** comes from AWS's own Dockerfile, which sets `EMULATOR_BIND_ADDRESS=0.0.0.0`. Without that, Docker couldn't publish the port. AWS publishes the `.rpm` for both `x86_64` and `aarch64`.
- **GitHub:**
  - The repo is public, under the work account `asukhov-sciencesoft`.
  - Pushes go over HTTPS through `gh`'s credential helper, because `gh` is the client logged in to the work account.
  - Commits in this repo use the name "Alexander Sukhovetchenko" and the work account's GitHub no-reply address, `191266608+asukhov-sciencesoft@users.noreply.github.com` (the user's decision). Both are set in the repo's local git config, which isn't committed.

## Approaches considered (what the emulator test runs before any module exists)

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | A throwaway smoke config with one resource per AWS service, deleted in slice 2 once real module tests cover each service | Settles the provider question now. Costs one small file that gets thrown away. |
| B | Emulator plumbing only, with no tests until modules exist | Smallest, but a failure surfaces only after modules are written on top of the assumption. |
| C | Pull slice 1's state-bucket module forward | The code is real, but it only proves S3 and blurs the slice boundary. |

The user picked A.

## Decided

**Repository and branch:**
- Public repo `asukhov-sciencesoft/aws-infra-template`; the default branch stays `master`.
- `.claude/` is never committed.
- Slice specs and plans in `docs/superpowers/` are published with the repo, next to the ADRs.

**Emulator:**
- Runs in Docker everywhere, at an exact version pinned in one place ([ADR-0015](../../adr/0015-aws-emulator-tests.md)).
- Version: the latest from `versions.json` when the slice is built.

**Smoke test:**
- Runs in `eu-central-1`, against the emulator only.
- Deleted in slice 2.

**betterleaks:**
- A pre-commit hook on staged changes, switched on by mise's `postinstall` hook ([ADR-0017](../../adr/0017-betterleaks-secret-scanning.md)).
- Default rules; `--validation` off.

## The design

### Files

```
.gitignore
mise.toml
mise.lock
.githooks/pre-commit
.tflint.hcl
Makefile
README.md                          (short, see below)
scripts/emulator/Dockerfile
scripts/emulator-test.sh
terraform/emulator-smoke/main.tf
terraform/emulator-smoke/tests/smoke.tftest.hcl
.github/workflows/checks.yml
docs/                              (existing; ADR-0017 flag fix, design.md "Verify first" table updated)
```

### mise config
- **Tools:** `terraform`, `tflint`, `trivy`, `betterleaks` and `jq`, each pinned to an exact version in `mise.toml`.
- **Host prerequisites:** `mise`, `git`, `make`, `curl` and Docker.
- **Lockfile:** `[settings] lockfile = true`, locked for `linux-x64`, `linux-arm64`, `macos-x64` and `macos-arm64`, so teammates on Macs and Arm machines install from the lock.
- **`min_version`:** the oldest mise the build was tested with.
- **`postinstall` hook:** runs `git -C '{{config_root}}' config core.hooksPath .githooks`, which is idempotent and touches only this repo.
- **Running tools:** with mise's shell activation, plain `make test` works. Without it, `mise exec -- make test`.

### Pre-commit hook
`.githooks/pre-commit` runs:

```
betterleaks git --pre-commit --staged --no-banner --redact --verbose
```

If `betterleaks` isn't on `PATH`, the hook fails with "run `mise install` first". `git commit --no-verify` remains the conscious escape hatch.

### Emulator runner: `scripts/emulator-test.sh` (called by `make test`)
1. **Build the image.** Build `scripts/emulator/Dockerfile`, tagged `aws-emulator:<version>`.
   - The Dockerfile is AWS's documented one, with `ARG EMULATOR_VERSION=<pinned>` and the versioned `.rpm` URL.
   - That `ARG` line is the **only** place the version lives, and slice 7's Renovate rule will match it.
   - Docker's `TARGETARCH` picks the `x86_64` or `aarch64` package (builder's call), so the image also builds on Arm Macs.
2. **Start the emulator.**
   - Create a temporary directory and mount it as the container's `$HOME`, so the emulator's files never mix with the user's `~/.aws`.
   - Run the container detached on `127.0.0.1:${EMULATOR_PORT:-9297}`.
   - Set a `trap` that stops the container and deletes the temporary directory on any exit.
3. **Wait for health.** Poll `/__admin/health` for up to 60 s, then fail and print the container's logs.
4. **Point the AWS SDK at the emulator.**
   - Unset the real-credential variables.
   - Export the emulator variables, with `AWS_REGION=eu-central-1`.
   - Then **assert** that `AWS_ENDPOINT_URL` starts with `https://127.0.0.1:`. If it doesn't, abort before running any Terraform.
5. **Run the tests.**
   - Find every directory under `terraform/` that holds a `tests/*.tftest.hcl` file. **If there are none, fail.**
   - For each one, run `terraform init -backend=false` and then `terraform test`.
   - Report every directory's result, and exit non-zero if any failed.

### Smoke config: `terraform/emulator-smoke/`
- **Provider settings live in the `.tftest.hcl` file,** not in `main.tf`, so none of them end up in real modules.
  - The test file declares the AWS provider with `s3_use_path_style = true`.
  - **No per-service `endpoints {}` overrides** (builder's call). The whole point is to show the provider honours `AWS_ENDPOINT_URL`. A service that reaches the emulator only through an override counts as a **gap** and is reported. Otherwise every later test would need an endpoint list, and a test that forgot it would aim at real AWS.
  - **The safety net against real AWS** is that the runner clears all real credentials. A request that escapes to real AWS fails, because it's signed with emulator-only keys.
- **Resources:** the smallest resource per service that the template uses, enough to prove the provider reaches that service's API:

  | Service | Resource |
  |---|---|
  | EC2 / VPC | VPC, subnets, security group |
  | IAM | a role |
  | S3 | a bucket |
  | ECR | a repository |
  | SNS | a topic |
  | Secrets Manager | a secret and a value |
  | CloudWatch | a metric alarm and a log group |
  | RDS | a DB subnet group |
  | ElastiCache | a subnet group |
  | ELBv2 | an internal NLB and a target group |
  | EKS | a cluster, including its Auto Mode settings |
  | AWS Budgets | a budget |
- **Assertions:** one `run` block (`command = apply`) checks that each resource's ARN or ID is set and that region-bearing ARNs contain `eu-central-1`. `terraform test` destroys everything afterwards.
- **When the emulator can't create a resource:** remove that resource from the config and leave a comment linking the upstream issue in `aws/aws-emulator` (or saying none exists yet). List the gap in the slice's PR description. If a gap affects a service the template depends on, **report it to the user** rather than working around it: it may change ADR-0015 or the design.

### Lint: `make lint`
- **Formatting:** `terraform fmt -check -recursive` over `terraform/`.
- **Validation:** `terraform init -backend=false` and then `terraform validate` in every directory that holds `.tf` files.
- **tflint:**
  - Runs with `.tflint.hcl`, which enables the `terraform` recommended preset and the pinned `aws` ruleset plugin.
  - `tflint --init` downloads the plugin, which needs `GITHUB_TOKEN` in CI to avoid rate limits.
- **trivy:** `trivy config --exit-code 1 --severity HIGH,CRITICAL terraform/`, skipping `terraform/emulator-smoke/`. That config is deliberately bare test scaffolding.

### CI workflow: `.github/workflows/checks.yml`
- **Triggers:** `pull_request`, and `push` to `master`.
- **Permissions and limits:**
  - `permissions: contents: read`
  - a `concurrency` group that cancels superseded PR runs
  - `timeout-minutes` set on every job
- **Pinning:** every third-party action is pinned to a full commit SHA, with the version in a comment.
- **Jobs:** three parallel jobs, each running checkout, then `jdx/mise-action` with the mise version pinned, then plain `run:` steps:
  - **`secrets`:** checkout with `fetch-depth: 0`, then betterleaks over the new commits.
    - On a pull request, the range is `base.sha..head.sha`.
    - On a push, it's `before..after`. When `before` is all zeros (the first push), it scans the whole history.
  - **`lint`:** `make lint`.
  - **`emulator-test`:** `make test`, using the runner's own Docker.
- **Fork PRs** run the same checks. No secrets or cloud credentials are involved in this slice.

### README
- A short README: one paragraph on what this is, a status line ("v1 in progress, see docs/design.md"), prerequisites (mise, Docker, make), and two commands: `mise install` and `mise exec -- make test`.
- The full README is slice 8. This short one exists only because the repo is public.

### First publish
- **Repo-local git config:**
  - the name and no-reply email listed under Constraints
  - HTTPS remote `https://github.com/asukhov-sciencesoft/aws-infra-template.git`
  - `gh` as the credential helper for that remote
- **Create and push:** create the public repo with `gh repo create`, then push `master`. This happens only after the user's go-ahead at that step, because publishing is hard to undo.
- **First commit:** made with the hook active. It also carries the existing `docs/`.
- **PR proof:** a second small change goes through a pull request, which shows the PR trigger working.

## Done when

1. **Fresh clone:** after `mise install`:
   - `terraform version` and `betterleaks version` (through `mise exec --`) match `mise.lock`
   - `git config core.hooksPath` prints `.githooks`
2. **Hook works:** staging a file with a generated fake AWS secret key makes `git commit` fail. This is a one-off check during the build, not a committed test (builder's call). The file is created and deleted inside the check and never committed.
3. **Local checks pass:** `make lint` and `make test` pass. The smoke test has created and destroyed every listed resource, or each one it couldn't is commented and reported.
4. **CI on GitHub:**
   - The public repo exists, and its default branch is `master`.
   - The push to `master` ran `secrets`, `lint` and `emulator-test`, all green.
   - A pull request ran the same three checks, also green.
5. **Docs updated:**
   - ADR-0017 uses `--validation`.
   - The design's "Verify first" table marks two items as answered: the provider reaching the emulator, and betterleaks plus `jdx/mise-action`. Any emulator gaps are recorded in ADR-0015.

## Left to the builder

- Pinned versions for the tflint `aws` plugin and for each GitHub Action's commit SHA (use the latest stable).
- The smoke config's exact resource arguments, kept minimal.
- Whether `.terraform.lock.hcl` gets committed for `emulator-smoke`. It's throwaway, so ignoring it is fine.
- Whether CI caches the emulator image or mise's download store. Not needed unless the jobs turn out slow.

## Open, not blocking slice 0

- **License:** a public repository without a license means "all rights reserved". Which license to use, if any, is the user's call (and possibly ScienceSoft's).
- **Image secret scanning:** betterleaks v1.10.1 can't scan images, which affects ADR-0014 and ADR-0017. Decide before slice 7.
