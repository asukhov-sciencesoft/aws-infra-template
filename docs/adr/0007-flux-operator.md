# ADR-0007: Install Flux with the Flux Operator and a read-only key

## Status
Accepted

## Date
2026-11-26

## Context
The brief requires GitOps with Flux. Flux's documentation names `flux bootstrap` (the CLI) as the recommended install, with Terraform's `flux_bootstrap_git` and the Flux Operator as documented alternatives.

Both bootstrap methods commit Flux's own manifests into the repository and need a Git token with write access.

## Decision
- The `platform` state installs the **Flux Operator** with Helm.
- It also creates a **`FluxInstance`** that:
  - syncs `gitops/clusters/<env>` from this repository
  - is pinned to a Flux minor version, so only patch releases install automatically
  - authenticates with a **read-only deploy key**, created in `bootstrap/` and kept in Secrets Manager

## Alternatives Considered

### `flux bootstrap github` (CLI)
- Pros: the path Flux's documentation recommends.
- Cons: an imperative step outside Terraform; commits into the repo; needs a write token.
- Rejected.

### Terraform `flux_bootstrap_git`
- Pros: stays in Terraform.
- Cons: the same commit behaviour and write access.
- Rejected.

## Consequences
- Flux never writes to the repository, so Flux image automation is off the table ([ADR-0008](0008-protected-master-and-image-tag-commits.md)).
- Flux minor-version upgrades arrive as Renovate PRs ([ADR-0016](0016-flox-and-renovate.md)).
- The deploy key's private key ends up in Terraform state. The state bucket is encrypted and access to it is restricted.
