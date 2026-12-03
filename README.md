# aws-infra-template

A production-grade AWS starting point for a small frontend + backend + PostgreSQL project, built with EKS, Flux and Terraform.

**Status:** v1 in progress — see [docs/design.md](docs/design.md).

## Prerequisites

- [mise](https://mise.jdx.dev/) (no account needed)
- Docker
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
