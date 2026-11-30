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
