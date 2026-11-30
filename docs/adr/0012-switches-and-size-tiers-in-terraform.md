# ADR-0012: Switches and size tiers live only in Terraform variables

## Status
Accepted

## Date
2026-11-26

## Context
v1 offers three choices: Valkey on or off, an S3 bucket on or off, and a size tier of S, M or L. Two places are affected by each one: the AWS resources and the Kubernetes manifests. If both had their own switch, every change would have to be made twice, and the two could drift apart.

## Decision
- `enable_valkey`, `enable_s3` and `size_tier` exist **only** in `terraform/envs/<env>/infra/terraform.tfvars`.
- Terraform passes the results to the cluster through `cluster-vars` ([ADR-0005](0005-two-states-and-cluster-vars.md)). A disabled service gets an **empty endpoint**.
- Terraform always creates the Secrets Manager entries External Secrets Operator expects, left empty when a service is off.
- The Kubernetes manifests **never change** when a switch flips. The backend skips any dependency whose endpoint is empty and reports it as "off" in `/api/status`.
- **Size tiers:**

| Tier | Peak RPS (rough) | Backend replicas (HPA min–max) | RDS | Valkey | NodePool CPU cap |
|---|---|---|---|---|---|
| S | up to ~50 | 2–4 | db.t4g.micro | cache.t4g.micro | 16 vCPU |
| M | ~50–300 | 2–8 | db.t4g.medium | cache.t4g.small | 32 vCPU |
| L | ~300–1000 | 3–16 | db.m7g.large | cache.m7g.large | 64 vCPU |

- The frontend always runs 2 replicas.
- Anything above L is outside the template.

## Alternatives Considered

### Kustomize components switched on in each environment's overlay
- Pros: no unused objects in the cluster.
- Cons: every switch must be flipped in two places, and they can drift apart.
- Rejected.

## Consequences
- **Leftovers when a service is off:**
  - empty Secrets Manager entries exist (about $0.40 a month each)
  - the NetworkPolicies still allow egress to Valkey and S3, which is harmless
- **RPS ranges are rough:** the cost of one request varies widely between apps, so load tests should correct the tier.
