# ADR-0004: Terraform with thin wrappers over terraform-aws-modules

## Status
Accepted

## Date
2026-11-26

## Context
The brief requires Terraform. The modules must be reusable by future projects and should encode our defaults once, not in every environment.

## Decision
- **Terraform**, avoiding Terraform-only features (HCP Terraform, Stacks) so OpenTofu stays possible.
- Each module in `terraform/modules/` **wraps a pinned [terraform-aws-modules](https://github.com/terraform-aws-modules) module** (vpc, eks, rds, elasticache, s3-bucket).
  - The wrapper holds our defaults: encryption, tags, logging and the size-tier lookup.
  - It exposes only the few inputs the template supports.
- We write our own modules only where no community module fits: `github-oidc`, `flux` and `alarms`.
- State lives in S3 with **S3's native locking** (Terraform ≥ 1.10), so no DynamoDB table.
- Names follow `<project>-<env>-…`, with `default_tags` for project, env, managed-by and repo.
- AWS-managed encryption keys; no customer-managed KMS keys in v1.
- The region is a variable, defaulting to `eu-central-1`.

## Alternatives Considered

### OpenTofu
- Pros: open-source license.
- Cons: clients most often already run Terraform.
- Not chosen. The code stays compatible, so switching later is possible.

### Raw resources
- Pros: full control.
- Cons: much more code and many more edge cases to get wrong.
- Rejected.

### Calling community modules directly from each environment
- Pros: one less layer.
- Cons: our defaults would be repeated in every environment and drift apart.
- Rejected.

## Consequences
- Community module upgrades arrive as Renovate PRs ([ADR-0016](0016-flox-and-renovate.md)).
- Each module carries its own `terraform test` files run against the AWS Emulator ([ADR-0015](0015-aws-emulator-tests.md)).
