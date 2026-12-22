# ADR-0005: Two Terraform states per environment; `cluster-vars` handoff to Flux

## Status
Accepted

## Date
2026-11-26

## Context
Terraform's Kubernetes and Helm providers need a running cluster at the moment they are configured. The Kubernetes provider's documentation warns against creating a cluster in the same module that then uses those providers: plans break when the cluster is replaced or destroyed.

Flux manifests also need values that only Terraform knows: database and cache endpoints, the bucket name, the NLB target group ARN, and the numbers that come from the size tier.

## Decision
- Each environment has **two states**:
  - `envs/<env>/infra`: all AWS resources.
  - `envs/<env>/platform`: the custom NodePool, the Flux Operator, the `FluxInstance` and the `cluster-vars` ConfigMap. It reads the `infra` outputs through `terraform_remote_state`.
- `bootstrap/` is a third state, created once per account and applied locally by an admin.
- `platform` writes a **`cluster-vars` ConfigMap** in `flux-system`. Flux Kustomizations fill `${vars}` into manifests from it through `postBuild.substituteFrom`.
- `cluster-vars` never holds secrets; External Secrets Operator delivers those ([ADR-0009](0009-secrets-and-database-auth.md)).
- Terraform creates the Pod Identity associations, so manifests never contain IAM role ARNs.

## Alternatives Considered

### One state per environment
- Pros: one apply.
- Cons: breaks on cluster replacement or destroy, as the provider documentation warns.
- Rejected.

### Values passed through SSM Parameter Store and pulled in by External Secrets Operator
- Pros: no Kubernetes provider needed for the values.
- Cons: more moving parts; the platform state needs the Kubernetes provider anyway to install Flux.
- Rejected.

### Terraform writing values into files committed to the repo
- Rejected: generated commits and drift between the repo and the real resources.

## Consequences
- Apply order is `bootstrap` → `infra` → `platform`; destroy runs in reverse (`scripts/destroy.sh`).
- Flux runs on the custom NodePool, so the pool must exist before Flux, and Terraform owns it.
- The `platform` plan needs to reach the EKS API, which shapes the API endpoint decision ([ADR-0011](0011-internal-nlb-and-api-endpoint.md)).
