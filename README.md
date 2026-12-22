# aws-infra-template

A production-grade AWS starting point for a small frontend + backend + PostgreSQL project, built with EKS, Flux and Terraform.

**Status:** v1 in progress — see [docs/design.md](docs/design.md).

## Prerequisites

- [mise](https://mise.jdx.dev/) (no account needed)
- Docker
- AWS CLI v2
- `make`

## Quick start

```sh
mise install
mise exec -- make test
```

`mise install` also turns on the pre-commit secret scan. `make test` runs the Terraform tests against the AWS Emulator in Docker; nothing touches real AWS.

## Bootstrap an account

Creates the Terraform state bucket, the CI roles, the Flux deploy key, the `dev` environment and the `master` ruleset. An admin runs it once per account.

Prerequisites: an AWS admin profile (for example from `aws login`, selected with `AWS_PROFILE`), a `gh` login, and `terraform/bootstrap/account.auto.tfvars` (gitignored) containing `aws_account_id = "<12 digits>"`.

```sh
FIRST_RUN=1 mise exec -- make bootstrap   # first time in an account
mise exec -- make bootstrap               # afterwards
```

Never use `FIRST_RUN=1` on an account that is already bootstrapped: it starts from empty state, and if that apply ever succeeded, `-force-copy` would overwrite the real state in the bucket.

To remove everything again, follow the [wipe runbook](docs/runbooks/wipe-account.md).

## Plan and apply the dev infrastructure

VPC, EKS Auto Mode, internal NLB, ECR and the alerts topic live in `terraform/envs/dev/infra`. It needs the bootstrapped state bucket (`terraform/bootstrap/backend.hcl`) and a gitignored `terraform/envs/dev/infra/account.auto.tfvars` with `aws_account_id`, `admin_principal_arns` and `alert_email`. Select the credentials with `AWS_PROFILE`, then:

```sh
mise exec -- make plan
mise exec -- make apply
```

`make plan` and `make apply` run `infra` first, then `platform` (the custom NodePool, Flux and `cluster-vars`). `platform` needs its own gitignored `terraform/envs/dev/platform/account.auto.tfvars` with `aws_account_id`. On a fresh account the `platform` plan fails until `infra` is applied, because it reads the `infra` state. To test unmerged `gitops/` changes, set `TF_VAR_flux_branch=<branch>` so Flux syncs that branch. The `platform` state logs in to the cluster with a 15-minute token read at plan time, so approve its apply promptly, and re-plan a saved plan older than about 5 minutes.

Terraform's working directories are `.tfdata/dev-infra` and `.tfdata/dev-platform` (kept outside `terraform/` so `make lint` doesn't scan downloaded modules). If you run terraform by hand in `terraform/envs/dev/infra` or `platform`, e.g. `terraform destroy`, first `export TF_DATA_DIR="$PWD/.tfdata/dev-infra"` (or `dev-platform`) from the repo root.

After the first `make apply`, run `mise exec -- make images` (needs Docker with buildx) and commit the new tags, until slice 7's CI workflow exists; otherwise Flux reports image-pull errors.

awscli is not managed by mise, because its mise build doesn't run on NixOS. Use your system `aws` (v2).
