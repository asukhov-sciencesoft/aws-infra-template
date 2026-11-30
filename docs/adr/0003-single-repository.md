# ADR-0003: Keep Terraform, GitOps and app source in one repository

## Status
Accepted

## Date
2026-11-26

## Context
The Terraform code, the Flux manifests and the sample app source could share one repo or be split into infra, gitops and apps repos.

Splitting would separate write access. If Flux updated image tags itself, it would need write access to the repo it watches. In a single repo, that access would also cover the Terraform code that CI applies with admin rights.

## Decision
One repository with `terraform/`, `gitops/`, `services/` and `.github/workflows/`.

The write-access boundary is kept by other means:
- Flux gets a **read-only** deploy key ([ADR-0007](0007-flux-operator.md)).
- New image tags are committed by CI through a GitHub App, never by Flux ([ADR-0008](0008-protected-master-and-image-tag-commits.md)).
- Workflows are path-filtered, so a commit under `gitops/` never triggers a Terraform apply.

## Alternatives Considered

### Two repos (infra and gitops)
- Pros: the cluster could never reach the Terraform code.
- Cons: two repos to create, protect and hand over, for one small team.
- Deferred until teams or permissions require a split.

### Three or more repos (adding app repos)
- Deferred, for the same reason.

## Consequences
- One repo to clone, review and hand over.
- The path filters on workflows must stay accurate; they are what keeps the bot's tag-bump commits from triggering Terraform.
