# ADR-0002: Start with one internal-only dev environment on a cheap profile

## Status
Accepted

## Date
2026-11-26

## Context
The template targets greenfield projects, which always start with a dev environment. Staging and prod come later.

Every environment carries fixed costs: the EKS control plane alone is $0.10 per hour (about $73 a month), and NAT gateways, a load balancer and RDS come on top.

Landing-zone concerns (AWS Organizations, SCPs, Identity Center, central logging) usually belong to the client or to Control Tower, not to a project.

## Decision
- v1 builds **only `dev`**, in **one existing AWS account**. No landing zone.
- Dev is **internal-only**: no public application endpoints. How the team reaches it is deferred ([ADR-0011](0011-internal-nlb-and-api-endpoint.md)).
- Environment-specific parts live in `terraform/envs/<env>/`, `gitops/clusters/<env>/` and the `<env>` overlays. Adding `staging` means copying the `dev` directories.
- Dev runs a **cheap profile**:
  - one NAT gateway
  - single-AZ RDS with 7 days of backups and no deletion protection, so teardown works
  - a single Valkey node
  - Spot instances allowed
- The high-availability settings (a NAT gateway per AZ, Multi-AZ RDS, Valkey replicas) exist as module variables.

## Alternatives Considered

### An account and a cluster per environment from day one
- Pros: standard isolation; staging and prod exist from the start.
- Cons: fixed costs multiply; greenfield projects don't need them yet.
- Deferred until a project needs them.

### One cluster with a namespace per environment
- Pros: cheaper.
- Cons: a staging mistake can take prod down.
- Rejected.

### Prod-grade settings in dev
- Pros: proves the high-availability path.
- Cons: roughly doubles dev's running cost.
- Rejected.

## Consequences
- The high-availability settings stay untested until someone applies a prod environment. "Production-ready" is proven only for what dev exercises.
- Account-level security services (CloudTrail, GuardDuty, Config, Security Hub) are out of scope; they belong to the account baseline.
