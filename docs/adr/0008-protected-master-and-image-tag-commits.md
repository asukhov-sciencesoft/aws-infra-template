# ADR-0008: Protected `master`; CI commits image tags through a GitHub App

## Status
Accepted

## Date
2026-11-26

## Context
- Something has to write each new image tag into `gitops/`.
- Flux image automation would need write access to a repository that also holds the Terraform code CI applies with admin rights ([ADR-0003](0003-single-repository.md)).
- `master` must be protected, because a merge to `master` triggers `terraform apply`.
- GitHub rulesets can exempt roles, teams, GitHub Apps and Dependabot. The documentation doesn't list the built-in workflow token (`GITHUB_TOKEN`), so a protected `master` blocks commits made with it.

## Decision
- `bootstrap/` creates a **ruleset on `master`** through Terraform's GitHub provider: changes need a pull request and passing checks.
- A **dedicated GitHub App**, installed only on this repository, is the **only actor that can bypass** the ruleset.
- On `master`, the app workflow:
  1. builds images for amd64 and arm64
  2. pushes them to ECR, tagged with the git SHA (ECR tags are immutable), using the `ci-ecr-push` role ([ADR-0014](0014-ci-checks-and-roles.md))
  3. commits the new tag into `gitops/apps/<app>/overlays/dev/` ([ADR-0019](0019-flux-repository-layout.md)) with a short-lived token minted from the App
- The same App's token runs Renovate ([ADR-0018](0018-mise-and-renovate.md)).

## Alternatives Considered

### Flux image automation
- Pros: no CI commit step.
- Cons: the cluster would hold a write key to the repository that contains the Terraform code.
- Rejected.

### Tag-bump PR with auto-merge, nobody exempt from the rule
- Pros: fully auditable.
- Cons: every deploy becomes a PR and waits several minutes for checks.
- Rejected.

### Unprotected `master`
- Rejected: merges trigger `terraform apply`.

## Consequences
- **Manual step:** create the GitHub App and store its ID and private key as Actions secrets. GitHub doesn't let Terraform create Apps.
- **No loops:** tag bumps touch only `gitops/apps/*/overlays/dev/`, and the Terraform and app-build workflows only run when their own paths change.
- **First deploy:** until the first image build, Flux reports image-pull errors. The README documents running the app workflow once by hand.
