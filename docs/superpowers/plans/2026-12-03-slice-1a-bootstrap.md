# Slice 1a: Bootstrap code and emulator tests — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close #3 and #4, then build `terraform/bootstrap/` (state bucket, GitHub OIDC and three CI roles, Flux deploy key, `dev` environment, ruleset on `master`) with emulator tests, `make bootstrap`, and the full-wipe runbook — all without real AWS.

**Architecture:**
- **Safety net first:** every test file pins the provider to account `000000000000`, and `scripts/emulator-test.sh` refuses to run a test file that doesn't, and hides GitHub credentials.
- **Two modules:** `s3-bucket` (thin wrapper over `terraform-aws-modules/s3-bucket`) and `github-oidc` (plain resources).
- **`terraform/bootstrap/`** wires them with the deploy key and GitHub settings. Its emulator test mocks GitHub and overrides the bucket module (aws/aws-emulator#56).
- **`scripts/bootstrap.sh`** applies locally and migrates state into the bucket on the first run. It is only exercised for real in slice 1b.

**Tech Stack:** Terraform 1.17.2, hashicorp/aws `~> 6.74`, integrations/github `~> 6.13`, hashicorp/tls `~> 4.4`, terraform-aws-modules/s3-bucket 5.18.0, AWS Emulator 1.0.1031, bash.

**Spec:** [`docs/superpowers/specs/2026-11-30-slice-1-bootstrap-design.md`](../specs/2026-11-30-slice-1-bootstrap-design.md)

## Global Constraints

**Git and GitHub**
- Work on branch `slice-1a-bootstrap`, created from `master`. Commit identity is already set repo-locally (slice 0).
- Pushing the branch and opening the PR happen in Task 6. Merging needs the user's go-ahead.
- **Never committed:** an AWS account ID, a token, a private key, `account.auto.tfvars`, `backend_override.tf`, any `*.tfstate`.

**No real AWS, no GitHub writes**
- No step needs AWS credentials. No step may create anything on GitHub except the branch and the PR in Task 6.
- One-off checks below create temporary files; delete them in the same step and never commit them.

**Tools:** run through `mise exec --` (or with mise shell activation). Shell linting uses `nix run nixpkgs#shellcheck --`, as slice 0 did for actionlint.

**Terraform**
- `required_version = ">= 1.10"` in every `versions.tf`.
- Provider pins: `hashicorp/aws` `~> 6.74`, `integrations/github` `~> 6.13`, `hashicorp/tls` `~> 4.4`. Module pin: `terraform-aws-modules/s3-bucket/aws` `5.18.0`.
- Modules have no `provider` blocks and no `tags` inputs; tags come from the root's `default_tags`.
- Standard module layout: `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf` (tflint's recommended preset checks it).

**Every `*.tftest.hcl`** starts with exactly this provider block (the account guard, #4):

```hcl
provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}
```

**trivy findings:** never raise the severity threshold or skip a directory. A finding that the design accepts on purpose (for example SSE-S3 instead of a customer-managed key, ADR-0004, or `ecr:GetAuthorizationToken` needing `Resource = "*"`) gets an inline `#trivy:ignore:<ID>` comment directly above the resource, with a one-line reason.

**Test values** used across tasks: project `tpl`, GitHub owner `acme`, repo `app`, region `eu-central-1`, account `000000000000`.

## Review Focus

1. **A guard line that is commented out** (`# allowed_account_ids = …`) must not satisfy the runner's check. Test: Task 1, Step 4.
2. **A laptop with `GITHUB_TOKEN` exported and a `gh` login** must not give tests a GitHub token. Test: Task 1, Step 6.
3. **Renaming a CI job** in `checks.yml` would silently make the ruleset require a check that never reports, blocking every merge. Test: Task 4 asserts the ruleset's checks equal the job names in `checks.yml`.
4. **The bucket name in `backend.hcl` drifting from the bucket Terraform creates** would make the state migration target a bucket that doesn't exist. Design: `backend.hcl` is the single source of the name; Task 4 asserts it parses.
5. **A failed first run of `make bootstrap`** must leave the local state in place and resume on re-run. Test: Task 5, Step 4.

---

### Task 1: Safety net (#3, #4, GitHub credentials)

**Files:**
- Modify: `scripts/emulator-test.sh`
- Modify: `terraform/emulator-smoke/tests/smoke.tftest.hcl` (provider block)
- Add (docs commit): `docs/superpowers/specs/2026-11-30-slice-1-bootstrap-design.md`, this plan

**Interfaces:**
- Produces: the runner refuses, before Docker starts, any `*.tftest.hcl` under `terraform/` (pruning `.terraform/`) that has no line matching `^[[:space:]]*allowed_account_ids[[:space:]]*=[[:space:]]*\[[[:space:]]*"000000000000"[[:space:]]*\]`. It prints `emulator-test: <file> has no allowed_account_ids = ["000000000000"] guard` and exits 1.

- [ ] **Step 1: Branch, and commit the spec and plan**

Run: `git switch -c slice-1a-bootstrap && git add docs/superpowers && git commit -m "docs: slice 1 spec and slice 1a plan"`
Expected: one commit with the two files.

- [ ] **Step 2: Write the failing check for #3**

Create `terraform/guardcheck/main.tf` (empty `terraform {}` block) and `terraform/guardcheck/tests/x.tftest.hcl` (a `provider "aws" { region = "eu-central-1" }` block and `run "x" { command = plan }`).
Run: `mise exec -- make test 2>&1 | head -5`
Expected: the emulator starts (`emulator 1.0.1031 healthy`), so nothing refused the unguarded file. Ctrl+C is fine once that line appears.

- [ ] **Step 3: Implement the guard in `scripts/emulator-test.sh`**

- Move test discovery above the `docker info` check: collect test **files** with the existing `find`, then derive `DIRS` from them. Keep the "no terraform tests found" failure.
- For each file, grep for the regex in Interfaces; on a miss, print the message and exit 1.
- Delete the `[[ "$AWS_ENDPOINT_URL" == https://127.0.0.1:* ]]` line.

- [ ] **Step 4: Run the #3 checks**

Run: `mise exec -- make test; echo "exit=$?"` with the file from Step 2.
Expected: `terraform/guardcheck/tests/x.tftest.hcl has no allowed_account_ids … guard`, `exit=1`, and `docker ps -a --filter name=aws-emulator-test -q` prints nothing.
Then add `  # allowed_account_ids = ["000000000000"]` to the file's provider block and run again. Expected: the same refusal.
Delete `terraform/guardcheck/`.

- [ ] **Step 5: Hide GitHub credentials, and add the guard to the smoke test**

- In `scripts/emulator-test.sh`, next to the `AWS_*` clearing: `unset GITHUB_TOKEN GH_TOKEN GITHUB_APP_ID GITHUB_APP_INSTALLATION_ID GITHUB_APP_PEM_FILE` and `export GH_PATH=false` (comment: the GitHub provider falls back to `gh auth token`, run through `GH_PATH`).
- Replace the provider block in `terraform/emulator-smoke/tests/smoke.tftest.hcl` with the Global Constraints block, keeping its "no endpoints {}" comment.

- [ ] **Step 6: Run the GitHub and #4 one-off checks**

GitHub: create `terraform/ghcheck/main.tf` with a `required_providers` entry for `integrations/github` `~> 6.13` and `data "github_user" "me" { username = "" }`, plus `tests/x.tftest.hcl` with the guard provider block and `run "x" { command = plan }`.
Run: `GITHUB_TOKEN="$(gh auth token)" mise exec -- make test 2>&1 | grep -iE "401|auth|FAIL|PASS"`
Expected: `FAIL terraform/ghcheck` with a 401 / "Requires authentication" error. Delete `terraform/ghcheck/`.

#4: temporarily change the smoke test's guard to `["111111111111"]`.
Run: `mise exec -- make test 2>&1 | grep -iE "not allowed|FAIL"`
Expected: an `AWS account ID not allowed` error and `FAIL terraform/emulator-smoke`; it fails while configuring the provider, so nothing is planned. Revert the change.

- [ ] **Step 7: Green run, shellcheck, commit**

Run: `mise exec -- make test && nix run nixpkgs#shellcheck -- scripts/emulator-test.sh`
Expected: `PASS terraform/emulator-smoke`; shellcheck prints nothing.

```bash
git add scripts/emulator-test.sh terraform/emulator-smoke/tests/smoke.tftest.hcl
git commit -m "fix(emulator-test): refuse tests without the account guard; hide GitHub credentials" -m "Closes #3. Closes #4."
```

---

### Task 2: Module `s3-bucket`

**Files:**
- Create: `terraform/modules/s3-bucket/{main,variables,outputs,versions}.tf`
- Test: `terraform/modules/s3-bucket/tests/plan.tftest.hcl`

**Interfaces:**
- Produces: `module "…" { source = "../modules/s3-bucket" }` with inputs `name` (string, required) and `force_destroy` (bool, default `false`); outputs `id` (string, bucket name) and `arn` (string).

- [ ] **Step 1: Write the failing test `tests/plan.tftest.hcl`**

- Header comment: plan-only because the emulator can't create `aws_s3_bucket` with AWS provider ≥ 6.23 (https://github.com/aws/aws-emulator/issues/56); switch to `command = apply` when it's fixed.
- The guard provider block.
- `override_resource { target = module.this.aws_s3_bucket.this[0]; override_during = plan; values = { id = "tpl-tfstate", arn = "arn:aws:s3:::tpl-tfstate", bucket = "tpl-tfstate" } }` — without `override_during = plan` the bucket policy stays unknown at plan (checked in a spike).
- `variables { name = "tpl-tfstate" }`
- `run "defaults"`, `command = plan`, asserting:
  - `module.this.aws_s3_bucket_versioning_status == "Enabled"`
  - `strcontains(module.this.s3_bucket_policy, "aws:SecureTransport")`
  - `output.arn == "arn:aws:s3:::tpl-tfstate"` and `output.id == "tpl-tfstate"`

Public access block and object ownership aren't exposed by the registry module; they're left at its defaults (all four blocks on, `BucketOwnerEnforced`), and `trivy config` checks them.

- [ ] **Step 2: Run it to see it fail**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL"`
Expected: `FAIL terraform/modules/s3-bucket` (no `module.this`).

- [ ] **Step 3: Implement the module**

`main.tf`: `module "this"`, source `terraform-aws-modules/s3-bucket/aws`, version `5.18.0`, with `bucket = var.name`, `force_destroy = var.force_destroy`, `versioning = { enabled = true }`, `attach_deny_insecure_transport_policy = true`, and SSE `AES256` through `server_side_encryption_configuration`. No lifecycle rules.

- [ ] **Step 4: Run tests and lint**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL" && mise exec -- make lint`
Expected: `PASS terraform/modules/s3-bucket`, `PASS terraform/emulator-smoke`, lint exits 0 (any trivy finding handled per Global Constraints).

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/s3-bucket
git commit -m "feat(modules): s3-bucket wrapper with versioning, SSE-S3 and TLS-only policy"
```

---

### Task 3: Module `github-oidc`

**Files:**
- Create: `terraform/modules/github-oidc/{main,variables,outputs,versions}.tf`
- Test: `terraform/modules/github-oidc/tests/roles.tftest.hcl`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: inputs `project`, `github_owner`, `github_repo`, `state_bucket_arn`, `deploy_key_secret_arn` (all strings, required). Outputs `role_arns` (map with exactly the keys `ci-plan`, `ci-apply`, `ci-ecr-push`) and `oidc_provider_arn` (string).

Plain resources, not the `terraform-aws-modules/iam` submodules (the spec says why).

- [ ] **Step 1: Write the failing test `tests/roles.tftest.hcl`**

- The guard provider block.
- `variables`: `project = "tpl"`, `github_owner = "acme"`, `github_repo = "app"`, `state_bucket_arn = "arn:aws:s3:::tpl-tfstate"`, `deploy_key_secret_arn = "arn:aws:secretsmanager:eu-central-1:000000000000:secret:tpl/flux-deploy-key-AbCdEf"`.
- `run "trust"`, `command = apply`, asserting (decode with `jsondecode(aws_iam_role.this["<key>"].assume_role_policy)`):
  - the `token.actions.githubusercontent.com:sub` `StringEquals` value is exactly `repo:acme/app:pull_request` for `ci-plan`, `repo:acme/app:environment:dev` for `ci-apply`, `repo:acme/app:ref:refs/heads/master` for `ci-ecr-push`
  - every role requires `token.actions.githubusercontent.com:aud` = `sts.amazonaws.com`
  - no role's trust policy contains `StringLike` or a `*`
  - `keys(output.role_arns)` equals `["ci-apply", "ci-ecr-push", "ci-plan"]`
- `run "permissions"`, `command = apply`, asserting:
  - `ci-plan` has `arn:aws:iam::aws:policy/ReadOnlyAccess` attached, `ci-apply` has `arn:aws:iam::aws:policy/AdministratorAccess`, and `ci-ecr-push` has no managed policy
  - `ci-plan`'s inline policy allows `s3:PutObject` and `s3:DeleteObject` only on `arn:aws:s3:::tpl-tfstate/*.tflock`, and `secretsmanager:GetSecretValue` only on the deploy-key secret ARN
  - `ci-ecr-push`'s inline policy scopes push/pull actions to `arn:aws:ecr:eu-central-1:000000000000:repository/tpl-*`

- [ ] **Step 2: Run it to see it fail**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL"`
Expected: `FAIL terraform/modules/github-oidc`.

- [ ] **Step 3: Implement the module**

- `aws_iam_openid_connect_provider` with `url = "https://token.actions.githubusercontent.com"`, `client_id_list = ["sts.amazonaws.com"]`, no thumbprints.
- `aws_iam_role.this`, `for_each` over a `locals` map from role key to its `sub`; name `"${var.project}-${each.key}"`; trust policy: `sts:AssumeRoleWithWebIdentity`, principal = the provider ARN, `StringEquals` on `sub` and `aud`.
- `aws_iam_role_policy_attachment` for the two managed policies.
- `aws_iam_role_policy` for `ci-plan` (`s3:ListBucket` on the bucket, `s3:GetObject` on `bucket/*`, `s3:PutObject` + `s3:DeleteObject` on `bucket/*.tflock`, `secretsmanager:GetSecretValue` on the secret) and for `ci-ecr-push` (`ecr:GetAuthorizationToken` on `*`; `ecr:BatchCheckLayerAvailability`, `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage` on the repository pattern).
- The account ID and region for the ECR ARN come from `data "aws_caller_identity"` and `data "aws_region"`.

- [ ] **Step 4: Run tests and lint**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL" && mise exec -- make lint`
Expected: `PASS terraform/modules/github-oidc` plus the earlier PASS lines; lint exits 0.

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/github-oidc
git commit -m "feat(modules): github-oidc provider and ci-plan/ci-apply/ci-ecr-push roles"
```

---

### Task 4: `terraform/bootstrap/`

**Files:**
- Create: `terraform/bootstrap/{main,variables,outputs,versions}.tf`, `backend.hcl`, `terraform.tfvars`, `.terraform.lock.hcl`
- Test: `terraform/bootstrap/tests/bootstrap.tftest.hcl`

**Interfaces:**
- Consumes: `s3-bucket` (Task 2) and `github-oidc` (Task 3) as defined above.
- Produces for Task 5:
  - `backend.hcl` with exactly `bucket = "aws-infra-template-tfstate-eu-central-1"` and `region = "eu-central-1"`. It is the single source of the bucket name.
  - variables `project`, `region` (default `eu-central-1`), `aws_account_id` (validated `^[0-9]{12}$`, no default), `github_owner`, `github_repo`, `state_bucket_force_destroy` (bool, default `false`)
  - outputs `state_bucket` (name), `ci_role_arns` (map), `deploy_key_secret_arn`

- [ ] **Step 1: Write the failing test `tests/bootstrap.tftest.hcl`**

- The guard provider block; `mock_provider "github" {}`.
- `override_module { target = module.state_bucket; outputs = { id = "aws-infra-template-tfstate-eu-central-1", arn = "arn:aws:s3:::aws-infra-template-tfstate-eu-central-1" } }`, with a comment linking aws/aws-emulator#56.
- `variables`: `project = "tpl"`, `aws_account_id = "000000000000"`, `github_owner = "acme"`, `github_repo = "app"`.
- `run "bootstrap"`, `command = apply`, asserting:
  - `output.state_bucket == "aws-infra-template-tfstate-eu-central-1"` (the name parsed from `backend.hcl`)
  - the secret is named `tpl/flux-deploy-key` with `recovery_window_in_days == 0`; its version's JSON has exactly the keys `identity` and `identity.pub`, and `identity` starts with `-----BEGIN OPENSSH PRIVATE KEY-----`
  - the deploy key is `read_only`, titled `flux`, on repo `app`
  - the ruleset: `enforcement == "active"`, no bypass actors, `~DEFAULT_BRANCH` included, `deletion` and `non_fast_forward` on, `required_approving_review_count == 0`, and its required check contexts equal `toset(keys(yamldecode(file("../../.github/workflows/checks.yml")).jobs))` (Review Focus 3), each with `integration_id = 15368`
  - the `dev` environment has `custom_branch_policies = true`, `protected_branches = false`, and one deployment policy with `branch_pattern == "master"`
  - `keys(output.ci_role_arns)` equals `["ci-apply", "ci-ecr-push", "ci-plan"]`
- `run "rejects_bad_account_id"`, `command = plan`, `variables { aws_account_id = "123" }`, `expect_failures = [var.aws_account_id]`.

- [ ] **Step 2: Run it to see it fail**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL"`
Expected: `FAIL terraform/bootstrap`.

- [ ] **Step 3: Implement**

- `versions.tf`: the three providers; `backend "s3" { key = "bootstrap/terraform.tfstate", use_lockfile = true, encrypt = true }` (bucket and region come from `backend.hcl`).
- `main.tf`:
  - `provider "aws"`: `region = var.region`, `allowed_account_ids = [var.aws_account_id]`, `default_tags` `{ project = var.project, env = "bootstrap", managed-by = "terraform", repo = "${var.github_owner}/${var.github_repo}" }`
  - `provider "github"`: `owner = var.github_owner`
  - `locals { state_bucket_name = regex("bucket\\s*=\\s*\"([^\"]+)\"", file("${path.module}/backend.hcl"))[0] }`, with a comment: one source for the name, so the backend and the bucket can't drift
  - `module "state_bucket"` (`name = local.state_bucket_name`, `force_destroy = var.state_bucket_force_destroy`); `module "github_oidc"`
  - `tls_private_key` (`ED25519`); `aws_secretsmanager_secret` + version (JSON with `identity` = `private_key_openssh`, `identity.pub` = `public_key_openssh`); `github_repository_deploy_key`
  - `github_repository_environment` `dev` + `github_repository_environment_deployment_policy` (`master`)
  - `github_repository_ruleset` named `master`, `target = "branch"`, with the rules from the test; `strict_required_status_checks_policy = false`; the three `required_check` blocks generated from `["secrets", "lint", "emulator-test"]`
- `outputs.tf`: `state_bucket = local.state_bucket_name`, `ci_role_arns`, `deploy_key_secret_arn`.
- `terraform.tfvars`: `project = "aws-infra-template"`, `github_owner = "asukhov-sciencesoft"`, `github_repo = "aws-infra-template"`.
- `.terraform.lock.hcl`: from `terraform -chdir=terraform/bootstrap init -backend=false`; commit it.

- [ ] **Step 4: Run tests and lint**

Run: `mise exec -- make test 2>&1 | grep -E "PASS|FAIL" && mise exec -- make lint`
Expected: four PASS lines (`modules/s3-bucket`, `modules/github-oidc`, `bootstrap`, `emulator-smoke`); lint exits 0.

- [ ] **Step 5: Commit**

```bash
git add terraform/bootstrap
git commit -m "feat(bootstrap): state bucket, CI roles, Flux deploy key, dev environment and master ruleset"
```

---

### Task 5: `make bootstrap`, the wipe runbook, docs

**Files:**
- Create: `scripts/bootstrap.sh` (executable), `docs/runbooks/wipe-account.md`
- Modify: `Makefile`, `.gitignore`, `README.md`, `docs/design.md`

**Interfaces:**
- Consumes: Task 4's `backend.hcl`, variables and outputs.
- Produces: `make bootstrap` (calls `scripts/bootstrap.sh`); `FIRST_RUN=1 make bootstrap` for the first run in an account.

- [ ] **Step 1: Write the failing check**

Run: `mise exec -- make bootstrap; echo "exit=$?"`
Expected: `No rule to make target 'bootstrap'`, non-zero exit.

- [ ] **Step 2: Implement `scripts/bootstrap.sh` and the `bootstrap` target**

Behaviour, in order:
1. `cd` to the repo root; `D=terraform/bootstrap`. Always delete a stale `$D/backend_override.tf` first.
2. Stop with `bootstrap: create terraform/bootstrap/account.auto.tfvars containing aws_account_id = "<12 digits>"` if that file is missing.
3. **Local path** when `FIRST_RUN=1` or `$D/terraform.tfstate` exists (an unfinished first run):
   - write `$D/backend_override.tf` = `terraform { backend "local" {} }`
   - `terraform init -input=false`, then `terraform apply` (interactive, never `-auto-approve`)
   - delete the override, then `terraform init -input=false -migrate-state -force-copy -backend-config=backend.hcl`
   - confirm `terraform state list` (now reading the bucket) is non-empty, and only then delete `$D/terraform.tfstate` and `$D/terraform.tfstate.backup`
4. **Normal path** otherwise: `terraform init -input=false -reconfigure -backend-config=backend.hcl`, then interactive `terraform apply`.
5. On any failure (an `ERR` trap): print `bootstrap: stopped; local state (if any) is kept in terraform/bootstrap/terraform.tfstate. Fix the problem and re-run make bootstrap.`

Script header comment: who runs it (an admin, once per account, with AWS admin credentials such as an `aws login` profile in `AWS_PROFILE`, and a `gh` login), and the `aws configure export-credentials` fallback from the spec.

`.gitignore`: add `terraform/bootstrap/account.auto.tfvars` and `backend_override.tf`.

- [ ] **Step 3: Run the input checks**

Run: `mise exec -- make bootstrap; echo "exit=$?"` (no `account.auto.tfvars`)
Expected: the `create terraform/bootstrap/account.auto.tfvars …` message, `exit=2` (make's code for a failed recipe).
Run: `nix run nixpkgs#shellcheck -- scripts/bootstrap.sh`
Expected: no output.

- [ ] **Step 4: A failed first run keeps the local state** (Review Focus 5)

With `env -u AWS_PROFILE -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true`, a temporary `account.auto.tfvars` (`aws_account_id = "000000000000"`) and a temporary `$D/terraform.tfstate` containing `{"version": 4, "serial": 1, "lineage": "check", "terraform_version": "1.17.2", "outputs": {}, "resources": []}`:
Run: `… mise exec -- make bootstrap; echo "exit=$?"`
Expected: it takes the local path, fails at provider configuration (no credentials) before any prompt, prints the "stopped; local state … kept" line, exits non-zero, and `$D/terraform.tfstate` still exists unchanged (`cmp` against a copy). Then delete the temporary files and `$D/.terraform`.

- [ ] **Step 5: Write `docs/runbooks/wipe-account.md`**

The six steps and "manual leftovers" list from the spec's "Full-wipe runbook" section, as copy-paste commands. Step 2 reuses the `backend_override.tf` from `bootstrap.sh`. Step 3 is `terraform apply -var state_bucket_force_destroy=true`. Note at the top: it needs AWS CLI v2; slice 1b adds `awscli` to `mise.toml`.

- [ ] **Step 6: README and design.md**

- `README.md`: a "Bootstrap an account" section: prerequisites (AWS admin profile, `gh` login, `account.auto.tfvars`), `FIRST_RUN=1 make bootstrap` the first time and `make bootstrap` afterwards, and a link to the wipe runbook.
- `docs/design.md`:
  - "Verify first": add the row "GitHub OIDC trust rules refuse `ci-apply`/`ci-ecr-push`/`dev` from a PR | slice 1b"
  - "Done when" #6: "`make destroy` removes `infra` and `platform`; [the wipe runbook](runbooks/wipe-account.md) also removes `bootstrap`."

- [ ] **Step 7: Full local run, commit**

Run: `mise exec -- make lint && mise exec -- make test 2>&1 | grep -E "PASS|FAIL"`
Expected: lint exits 0; the four PASS lines.

```bash
git add scripts/bootstrap.sh Makefile .gitignore README.md docs/runbooks/wipe-account.md docs/design.md
git commit -m "feat: make bootstrap with state migration; full-wipe runbook"
```

---

### Task 6: PR and CI

**Files:** none new.

- [ ] **Step 1: Pre-flight**

Run: `git status --porcelain; git ls-files | grep -E "tfstate|account.auto|backend_override" ; git log --oneline master..`
Expected: a clean tree; the grep prints nothing; five commits (docs, Task 1–5).

- [ ] **Step 2: Push and open the PR**

Run: `git push -u origin slice-1a-bootstrap && gh pr create --base master --title "Slice 1a: bootstrap code and emulator tests" --body-file <body>`
The body lists the ADRs implemented (0004, 0005, 0007, 0008, 0014, 0015), says "Closes #3. Closes #4.", lists the emulator gap (aws/aws-emulator#56: the bucket is plan-tested and overridden in the bootstrap test).

- [ ] **Step 3: Checks green**

Run: `gh pr checks --watch`
Expected: `secrets`, `lint` and `emulator-test` pass. On a failure, fix it on the branch and re-push.

- [ ] **Step 4: STOP for the user's go-ahead to merge.** Then `gh pr merge --merge --delete-branch`, and confirm the push to `master` ran green with `gh run list --branch master --limit 1`.
