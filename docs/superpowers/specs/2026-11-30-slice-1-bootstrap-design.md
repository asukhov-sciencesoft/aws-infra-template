# Slice 1: Bootstrap — design

**Status:** Draft, 2026-11-30; revised 2026-12-03 after the builder check and the user's answers on teardown. Part of the v1 build described in [`docs/design.md`](../../design.md). Follows [slice 0](2026-11-30-slice-0-foundation-design.md).

## Why

Every later state needs somewhere to keep its Terraform state, and CI needs a way into AWS without long-lived keys. Slice 1 builds the `bootstrap` state, run once per AWS account by an admin:

- the Terraform state bucket
- GitHub OIDC and the three CI roles ([ADR-0014](../../adr/0014-ci-checks-and-roles.md))
- the read-only Flux deploy key, with its private key in Secrets Manager ([ADR-0007](../../adr/0007-flux-operator.md))
- the ruleset that protects `master` ([ADR-0008](../../adr/0008-protected-master-and-image-tag-commits.md))

It is also the slice where real AWS credentials first appear in this repo. So it first closes two gaps in slice 0's safety net, issues [#3](https://github.com/asukhov-sciencesoft/aws-infra-template/issues/3) and [#4](https://github.com/asukhov-sciencesoft/aws-infra-template/issues/4), before any test can run alongside real credentials.

## Goals

The slice ships in two parts, because the sandbox AWS account is still being provisioned by the support team.

**Slice 1a: code and emulator tests (no AWS needed)**
1. **#4:** every `terraform test` refuses to run unless the account is the emulator's (`000000000000`), and it refuses before anything is created.
2. **#3:** the guard in `scripts/emulator-test.sh` that can never fail is replaced by one that can: the script refuses to run if any test file lacks the account guard.
3. **No GitHub writes from tests:** emulator tests can't reach the real GitHub repo, even on a laptop with `GITHUB_TOKEN` set or a `gh` login.
4. **Modules:** `terraform/modules/s3-bucket` and `terraform/modules/github-oidc`, each with emulator tests.
5. **`terraform/bootstrap/`:** wires the modules, the deploy key, the `dev` GitHub environment and the ruleset, with an emulator test that runs a full apply and destroy.
6. **`make bootstrap`:** a script that handles the first run (local state, then migrated into the bucket it creates) and later re-runs.

7. **Full-wipe runbook:** `docs/runbooks/wipe-account.md` removes `bootstrap` too, for when the project ends.

**Slice 1b: real AWS (the sandbox account now exists)**
1. **Account check:** read-only look at the new account before the first apply (see "Account check" below).
2. **Apply:** `make bootstrap` is applied to the sandbox account, with the user approving the plan.
3. **Wipe rehearsal:** the runbook is followed once, then `make bootstrap` runs again from zero. Bootstrap is cheap and quick, so this is the cheapest moment to prove the wipe works.
4. **CI roles checked on real AWS:** a throwaway pull request proves the roles' trust rules (see "OIDC check" below).

## Non-goals

- **ECR repositories.** They belong to `envs/dev/infra` ([design](../../design.md#aws-resources-terraform)), so they come in slice 2. `ci-ecr-push` is scoped by repository name in advance.
- **Plan and apply workflows, the GitHub App, and the App as ruleset bypass actor.** Slice 7.
- **Proving `ci-apply` and `ci-ecr-push` work from `master`.** That needs a merged workflow on `master`; it is proved in slice 7. Slice 1b proves only that a pull request *can't* assume them.
- **Flux's `known_hosts` and other Flux-side secret fields.** Slice 3 adds what the Flux Operator needs.
- **`make destroy` and `scripts/destroy.sh`.** Slice 8. By the user's decision, `make destroy` removes `infra` and `platform` but **leaves `bootstrap` in place**; removing `bootstrap` is the manual runbook this slice writes.
- **Bumping the emulator version.** It was bumped to 1.0.1031 in its own PR just before this slice; further bumps go in their own PR ([ADR-0015](../../adr/0015-aws-emulator-tests.md)).
- **Issues #5–#10.** Not in scope; #9 (secret scan after a force-push) mostly stops mattering once the ruleset blocks force-pushes.
- **The full README.** Slice 8.

## Anti-goals

Slice 1 counts as a failure, even if every check is green, when any of these happens:

- **A test creates something outside the emulator,** in AWS or on GitHub.
- **Code in a pull request can assume `ci-apply` or `ci-ecr-push`,** or can deploy to the `dev` GitHub environment.
- **The AWS account ID, a token or the deploy key's private key lands in the public repo.**
- **`make bootstrap` loses the bootstrap state,** for example when the migration into the bucket fails halfway.
- **The wipe runbook leaves something behind** that the project created, in AWS or on GitHub, without saying so.

## Constraints and facts (checked 2026-11-30)

- **The emulator still can't create `aws_s3_bucket`** with AWS provider ≥ 6.23 (we pin `~> 6.74`). The provider reads bucket tags through S3 Control, and the SDK dials `000000000000.127.0.0.1`, which doesn't resolve. Upstream: [aws/aws-emulator#56](https://github.com/aws/aws-emulator/issues/56).
  - It still fails on 1.0.918 and on 1.0.1031 (2026-12-03), despite a server-side fix to S3 Control; the problem is on the client side.
  - Pointing `AWS_ENDPOINT_URL` at `localhost` instead hangs.
  - #56 describes a workaround (a stub server that answers S3 Control with `MethodNotAllowed`), rejected below.
- **`allowed_account_ids = ["000000000000"]` works against the emulator.** Tried on 1.0.918 in a scratch copy: the provider configures, and the other resources apply.
- **The GitHub provider (integrations/github 6.13.0) finds a token on its own.** In order: `token` / `GITHUB_TOKEN`, then GitHub App settings (`GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PEM_FILE`), then it runs `gh auth token` (the binary named by `GH_PATH`, default `gh`). So clearing `GITHUB_TOKEN` alone isn't enough on a laptop with a `gh` login.
- **`terraform test`** (Terraform 1.17) supports `mock_provider`, `override_resource` and `override_module`, and ignores the configuration's `backend` block. A `provider` block in a test file replaces the configuration's own.
- **Pinned versions:** `terraform-aws-modules/s3-bucket/aws` 5.18.0, `terraform-aws-modules/iam/aws` 6.11.3 (its `iam-oidc-provider` and `iam-role` submodules support GitHub OIDC: `enable_github_oidc`, `oidc_subjects`), `integrations/github` 6.13.0, `hashicorp/tls` 4.4.2.
- **GitHub OIDC:** pull requests from forks don't get an OIDC token, so a role trusting `pull_request` can only be assumed by PRs from branches in this repository.
- **GitHub OIDC `sub` format (found in 1b):** this repo uses immutable subjects (`use_immutable_subject: true` in `GET /repos/{owner}/{repo}/actions/oidc/customization/sub`), so `sub` carries the owner and repo IDs. Trust policies must match that format exactly.
- **Repository:** public, so rulesets and environment branch policies are available on the free plan.
- **Credentials from `aws login`:** the user signs in with AWS CLI v2's `aws login` flow. The Terraform AWS provider has read those credentials since early 2026 (hashicorp/terraform-provider-aws#45316); one open report says it behaves differently from the CLI (#45817). Fallback if it bites: `eval "$(aws configure export-credentials --format env)"` before Terraform.
- **The sandbox account's baseline is unknown:** whether it already has a GitHub OIDC provider (only one per URL per account) or organisation guardrails (SCPs, a required permissions boundary, mandatory tags, region limits).

## Approaches considered

### Testing the state bucket while the emulator can't create one

| | Approach | Trade-off |
|---|---|---|
| **1 (chosen)** | Plan-only test of the bucket module; the full `bootstrap` apply test overrides the bucket module and creates everything else for real | Nothing creates the bucket until the real apply in 1b. Matches ADR-0015's "documented skip" rule and needs no extra test code. |
| 2 | A stub server answering S3 Control with `MethodNotAllowed`, so the provider falls back to plain S3 (from #56) | Full coverage, but about 30 lines of test plumbing to maintain until upstream fixes it, and it needs public DNS (`nip.io`), so offline laptop runs break. |
| 3 | No bucket test; rely on `trivy config` and the real apply | Approach 1 minus its cheap checks. |

The user picked 1.

### Proving the CI roles' trust rules

The emulator doesn't evaluate IAM, so nothing local tests the central security promise of ADR-0014: code in a pull request can't assume `ci-apply`.

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | A throwaway workflow on a branch that is never merged: from a PR it must assume `ci-plan` and must be refused `ci-apply` and `ci-ecr-push` | One short PR in 1b. A trust-policy mistake shows up when the roles are written. |
| B | Wait for slice 7's real workflows | A mistake stays hidden for six slices. |

The user picked A.

### Order of work

The user's sandbox account isn't provisioned yet, so the slice splits into 1a (mergeable without AWS) and 1b (real apply and OIDC check). 1a merges before the ruleset exists; from 1b on, every change to `master` goes through a PR with green checks.

## The design

### Files

```
terraform/modules/s3-bucket/{main,variables,outputs,versions}.tf
terraform/modules/s3-bucket/tests/plan.tftest.hcl
terraform/modules/github-oidc/{main,variables,outputs,versions}.tf
terraform/modules/github-oidc/tests/roles.tftest.hcl
terraform/bootstrap/{main,variables,outputs,versions,backend}.tf
terraform/bootstrap/terraform.tfvars          project, region, GitHub owner and repo (no account ID)
terraform/bootstrap/.terraform.lock.hcl
terraform/bootstrap/tests/bootstrap.tftest.hcl
terraform/emulator-smoke/tests/smoke.tftest.hcl   (+ account guard)
scripts/emulator-test.sh                          (#3, GitHub credentials)
scripts/bootstrap.sh
Makefile                                          (+ bootstrap)
docs/runbooks/wipe-account.md
.gitignore                                        (+ *_override.tf, terraform/bootstrap/account.auto.tfvars)
README.md                                         (+ a short "Bootstrap an account" section)
docs/design.md                                    ("Verify first" row, "Done when" #6, see below)
```

### Account guard in every test (#4)

Every `*.tftest.hcl` declares its own `provider "aws"` with:

```hcl
provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}
```

The provider checks the account when it's configured, before planning, so a run aimed at the wrong account creates nothing. The smoke test gets the same line.

### `scripts/emulator-test.sh` changes (#3 and GitHub)

- **Remove** the `AWS_ENDPOINT_URL` check that can never fail.
- **Add, before Docker starts:** every `*.tftest.hcl` found under `terraform/` (same discovery as today, skipping `.terraform/`) must contain `allowed_account_ids = ["000000000000"]`, allowing for whitespace. Otherwise the script names the file and exits non-zero without running anything.
- **Hide GitHub credentials**, next to the existing `AWS_*` clearing:
  - unset `GITHUB_TOKEN`, `GH_TOKEN`, `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PEM_FILE`
  - export `GH_PATH=false`, so the provider's `gh auth token` fallback gets nothing
- Tests still use `mock_provider "github"`. Hiding credentials is the second layer: a test that forgets the mock fails with an authentication error instead of writing to the real repo.

### Module `s3-bucket`

A thin wrapper over `terraform-aws-modules/s3-bucket/aws` 5.18.0 ([ADR-0004](../../adr/0004-terraform-thin-wrappers.md)). Slice 6 reuses it for the optional app bucket.

- **Inputs:** `name`, `force_destroy` (default `false`; the wipe runbook needs it), plus whatever slice 1 needs. Nothing speculative.
- **Fixed defaults:**
  - versioning on
  - SSE-S3 encryption (AWS-managed keys)
  - all four public-access-block settings on
  - object ownership `BucketOwnerEnforced`
  - a bucket policy that denies non-TLS requests
- **Outputs:** `id`, `arn`.
- **Test (`tests/plan.tftest.hcl`):** `command = plan`, with a header comment linking aws/aws-emulator#56 to explain why it doesn't apply. The registry module exposes only some settings as outputs, so the test asserts versioning and the TLS-only policy (the bucket is overridden with `override_during = plan` so the policy is known); public access block, encryption and ownership are checked by `trivy config`.

### Module `github-oidc`

Our own module ([ADR-0004](../../adr/0004-terraform-thin-wrappers.md) lists it), written with plain resources. The `terraform-aws-modules/iam` submodules were considered and dropped while planning: `iam-oidc-provider` fetches GitHub's TLS certificate over the network on every test run (AWS no longer uses the thumbprint), and the trust policy is the thing under test, so it should be readable in the module.

- **Creates:** the GitHub OIDC provider (`token.actions.githubusercontent.com`, audience `sts.amazonaws.com`) and three roles.
- **Inputs:** `project`, `github_owner`, `github_repo`, `state_bucket_arn`, `deploy_key_secret_arn`. Tags come from the root's `default_tags`.

| Role | Trust: the token's `sub` must equal | Permissions |
|---|---|---|
| `<project>-ci-plan` | `repo:<owner>/<repo>:pull_request` | `ReadOnlyAccess`; read the state bucket, and write/delete only `*.tflock` objects in it (S3 native locking); `secretsmanager:GetSecretValue` on the deploy-key secret |
| `<project>-ci-apply` | `repo:<owner>/<repo>:environment:dev` | `AdministratorAccess` |
| `<project>-ci-ecr-push` | `repo:<owner>/<repo>:ref:refs/heads/master` | `ecr:GetAuthorizationToken`; push and pull on `arn:aws:ecr:<region>:<account>:repository/<project>-*` |

- **Exact matches only** (`StringEquals`, no wildcards), plus `aud = sts.amazonaws.com`.
- **Outputs:** the three role ARNs and the OIDC provider ARN.
- **Test (`tests/roles.tftest.hcl`):** applies to the emulator. Since the emulator doesn't evaluate IAM, it asserts the trust policies' *content*: it decodes each role's assume-role policy and checks the exact `sub` value. In particular, neither `ci-apply` nor `ci-ecr-push` accepts `…:pull_request`.

### `terraform/bootstrap/`

- **Providers:**
  - `aws`: `region` variable, `allowed_account_ids = [var.aws_account_id]`, `default_tags` (project, env `bootstrap`, managed-by `terraform`, repo)
  - `github`: `owner = var.github_owner`; the token comes from the admin's `gh` login
- **Backend:** partial `backend "s3" {}` with `key = "bootstrap/terraform.tfstate"`, `use_lockfile = true`, `encrypt = true`. Bucket and region live in a committed `backend.hcl`, which is also where Terraform reads the bucket's name from, so the two can't drift.
- **Variables:**
  - `project`, `region` (default `eu-central-1`), `github_owner`, `github_repo`: in the committed `terraform.tfvars`
  - `aws_account_id`: no default. It lives in the gitignored `account.auto.tfvars` (the repo is public), and the script stops with a clear message when it's missing.
- **Resources:**
  - `module "state_bucket"` (`s3-bucket`), named as in `backend.hcl` (`aws-infra-template-tfstate-eu-central-1`), with `force_destroy = var.state_bucket_force_destroy` (default `false`; only the wipe runbook sets it)
  - `module "github_oidc"`
  - **Flux deploy key:**
    - `tls_private_key` (ED25519)
    - `github_repository_deploy_key`, `read_only = true`, title `flux`
    - `aws_secretsmanager_secret` `<project>/flux-deploy-key` with `recovery_window_in_days = 0`, so teardown and re-bootstrap don't collide with a secret pending deletion
    - a secret version holding JSON with `identity` (OpenSSH private key) and `identity.pub`
  - **`dev` GitHub environment:** `github_repository_environment` with custom branch policies on, and one `github_repository_environment_deployment_policy` allowing only `master`. This is what makes `ci-apply`'s `environment:dev` trust safe.
  - **Ruleset** `github_repository_ruleset` on the default branch, enforcement `active`, no bypass actors:
    - pull request required, 0 approvals (one maintainer merges their own PRs)
    - required status checks `secrets`, `lint`, `emulator-test` from GitHub Actions (integration ID 15368), not strict
    - block deletion and force-pushes
- **Outputs:** bucket name, role ARNs, deploy-key secret ARN.
- **Test (`tests/bootstrap.tftest.hcl`):**
  - one `run`, `command = apply`, with the account guard provider
  - `mock_provider "github"`
  - `override_module` for `module.state_bucket` (documented skip, aws/aws-emulator#56), with fixed `id`/`arn` outputs
  - `variables { aws_account_id = "000000000000" … }`
  - asserts: the secret and its version exist; the deploy key is read-only; the ruleset requires exactly `secrets`, `lint` and `emulator-test`; the environment's only branch policy is `master`
  - `terraform test` destroys everything afterwards. That covers ADR-0015's full apply and destroy of `bootstrap/`, minus the bucket.

### `make bootstrap` (`scripts/bootstrap.sh`)

Run locally by an admin, with AWS admin credentials for the target account and a `gh` login.

1. **Check inputs:** stop if `account.auto.tfvars` is missing.
2. **First run** (the state bucket doesn't exist yet):
   - write a gitignored `backend_override.tf` that selects the local backend
   - `init`, then `apply` (interactive: the admin reads the plan and types `yes`)
   - remove the override, then `init -migrate-state -force-copy` with the S3 backend settings
   - delete the local state files only after the migration succeeds
3. **Later runs:** `init` with the S3 backend, then an interactive `apply`.
4. **Partial failure:** if the apply or the migration fails, the local state stays where it is and the script says how to resume. Re-running the script picks up from there.

The first run is explicit: `FIRST_RUN=1 make bootstrap`. A local `terraform.tfstate` left by an unfinished first run also selects the local path, so a plain re-run resumes.

### OIDC check (slice 1b, throwaway)

- **Branch `oidc-check`**, never merged. It holds only `.github/workflows/oidc-check.yml`, triggered by `pull_request`, with actions pinned to SHAs.
- **Keeping the account ID private:** a closed PR's commits and a public repo's Actions logs stay readable, so the account ID goes in neither.
  - The workflow builds role ARNs from an Actions secret `AWS_ACCOUNT_ID`, set by hand with `gh secret set` in 1b. Slice 7's workflows reuse it.
  - `mask-aws-account-id: true` on every credentials step.
  - No step prints the caller identity.
- **Job `roles`** (`permissions: id-token: write, contents: read`), using `aws-actions/configure-aws-credentials`:
  - assume `ci-plan`, which must succeed
  - try `ci-apply` and `ci-ecr-push` with `continue-on-error`
  - a last step fails the job unless both were refused
- **Job `dev-env`** declares `environment: dev`. GitHub must refuse to run it, because the branch isn't `master`.
- **Afterwards:** record the outcome in this spec, without ARNs or the account ID. Close the PR unmerged and delete the branch.
- **Outcome (2026-12-03, PR #13):**
  - First run: GitHub refused `dev-env`, but `ci-plan` was refused too. The repo issues OIDC `sub` claims in GitHub's immutable format, `repo:<owner>@<owner_id>/<repo>@<repo_id>:<context>`, and the trust policies expected `repo:<owner>/<repo>:<context>`.
  - Fix: `github-oidc` takes a `subject_prefix` in the immutable format; `bootstrap` builds it from the `github_user` and `github_repository` data sources.
  - Re-run: `ci-plan` assumed; `ci-apply` and `ci-ecr-push` refused (`Not authorized to perform sts:AssumeRoleWithWebIdentity`); `dev-env` refused ("not allowed to deploy to dev due to environment protection rules"). The account ID appears in none of the job logs. PR closed unmerged, branch deleted.

### Account check (slice 1b, before the first apply)

Read-only, with the admin profile, using the pinned `awscli`:
- `sts get-caller-identity`: the right account; its ID goes into `account.auto.tfvars`
- `iam list-open-id-connect-providers`: if a `token.actions.githubusercontent.com` provider already exists, `github-oidc` gets an input to use it instead of creating one. That input is added only if needed.
- whether `eu-central-1` is enabled for the account
- any guardrail that refuses an action shows up as an access-denied error in the first plan or apply. A required permissions boundary or mandatory tags then become module inputs, and the user hears about it before anything is worked around.

### Full-wipe runbook (`docs/runbooks/wipe-account.md`)

For the end of the project, used once or twice. Manual steps with copy-paste commands:
1. `make destroy`, which removes `infra` and `platform` (slice 8; until then, `terraform destroy` in each, newest first).
2. Move `bootstrap`'s state back to local: the same `backend_override.tf` as `bootstrap.sh`, then `init -migrate-state -force-copy`.
3. `terraform apply -var state_bucket_force_destroy=true`, so the versioned bucket can be deleted with its contents.
4. `terraform destroy`. This removes the bucket, the CI roles, the OIDC provider, the deploy-key secret, the deploy key, the `dev` environment and the ruleset.
5. **Check that nothing is left:**
   - `aws resourcegroupstaggingapi get-resources --tag-filters Key=project,Values=<project>` in the region is empty
   - `aws iam list-roles` shows no `<project>-` roles
   - on GitHub, the repo has no deploy keys, rulesets or `dev` environment
6. Delete the local state files and `account.auto.tfvars`.

Manual things the runbook lists but doesn't remove: the `AWS_ACCOUNT_ID` Actions secret, the GitHub App (slice 7) and the SNS email subscription confirmation.

### Docs

- **`docs/design.md` "Verify first":** add "GitHub OIDC trust rules refuse `ci-apply`/`ci-ecr-push`/`dev` from a PR — slice 1b".
- **`docs/design.md` "Done when" #6:** "`make destroy` removes `infra` and `platform`; the wipe runbook also removes `bootstrap`."
- **README:** a short "Bootstrap an account" section with the prerequisites (AWS admin profile, `gh` login, `account.auto.tfvars`) and `make bootstrap`.

## Done when

**Slice 1a**
1. `make lint` and `make test` pass locally and in CI. The test summary shows `PASS` for `terraform/modules/s3-bucket`, `terraform/modules/github-oidc`, `terraform/bootstrap` and `terraform/emulator-smoke`.
2. **#4, one-off check:** with `allowed_account_ids` set to another account, a test fails at provider configuration and the output shows no resource being created.
3. **#3, one-off check:** a temporary test file without the guard makes `make test` refuse before Docker starts and name the file.
4. **GitHub, one-off check:** with `GITHUB_TOKEN` exported and a `gh` login present, a temporary test that reads an authenticated-only GitHub data source (no mock) fails with an authentication error. It reads, never writes.
5. The slice PR closes #3 and #4.

**Slice 1b**
6. **Account check** done and recorded here (without the account ID).
7. `make bootstrap` against the sandbox account: the user approved the plan, the apply succeeded, the state is in the bucket with no local state left, and a second run shows no changes.
8. **Wipe rehearsal:** following the runbook leaves the checks in its step 5 empty; `make bootstrap` then rebuilds from zero, and the user approves both the destroy and the re-apply.
9. **On GitHub:** after the re-apply, a direct push to `master` is refused; the `dev` environment allows only `master`; the read-only `flux` deploy key is listed.
10. **OIDC check PR:** `ci-plan` assumed; `ci-apply` and `ci-ecr-push` refused; the `dev-env` job blocked. The PR is closed unmerged, the branch is deleted and the results are recorded here.

## Left to the builder

- Exact inputs and outputs of the two modules, kept to what slice 1 uses.
- Lifecycle rules on the state bucket (for example, expiring old object versions).
- Assert wording, and how the one-off checks are run (as in slice 0, they are build-time checks, not committed tests).

## Calls made without asking

- ECR stays in `envs/dev/infra` (slice 2), following `design.md` over the earlier build-order table.
- Plan/apply workflows stay in slice 7, following the build order over the slice 0 spec.
- `ci-ecr-push` trusts **any** workflow on `master`, not only the app workflow as ADR-0014 says. Restricting it to one workflow means customising GitHub's OIDC `sub` claim for the whole repo; code on `master` is already reviewed. Revisit in slice 7.
- Bootstrap state migrates into the bucket it creates.
- No ruleset bypass actor until the GitHub App exists (slice 7); 0 required approvals.
- The AWS account ID stays out of git (`account.auto.tfvars`, gitignored).
- The deploy-key secret has no recovery window, so teardown and re-bootstrap work.
- The emulator was bumped to 1.0.1031 in its own PR before 1a (at the user's request); it doesn't fix the S3 gap either.
- The wipe runbook is written now and rehearsed in 1b, rather than in slice 8, because 1b is the only time a wipe costs nothing to redo.
- No `create_oidc_provider`-style input or permissions-boundary input until the account check shows one is needed.
- The account ID lives in an Actions secret, not in workflow files, and is masked in logs.
- `awscli` joins `mise.toml` in slice 1b, where the account check first runs it (ADR-0018). AWS publishes no checksums for it, so `mise.lock` holds only URLs, and it hasn't been tried on NixOS yet.
