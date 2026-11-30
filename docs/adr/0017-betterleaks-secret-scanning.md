# ADR-0017: Scan for secrets with betterleaks

## Status
Accepted

## Date
2026-11-26

## Context
A leaked credential is one of the most likely incidents for an infrastructure repo. A check that runs after a push comes too late: the secret is already in Git history.

[betterleaks](https://github.com/betterleaks/betterleaks) is a secrets scanner from the original Gitleaks authors (MIT license). As of 2026-11-26:
- its latest stable release is v1.10.1
- v2 is at release-candidate stage and changes the config format
- v1.10.1 is published as GitHub release binaries, which mise installs through the aqua registry
- it scans git history, staged changes and container images
- an optional `--validation` mode sends each secret it finds to the provider's API to check whether it works

## Decision
- **Version:** pinned to **v1.10.1** through mise ([ADR-0018](0018-mise-and-renovate.md)).
- **Before each commit:** a **pre-commit hook** in `.githooks/` scans staged changes. mise's `postinstall` hook switches it on when `mise install` runs (`git config core.hooksPath .githooks`).
- **In CI (blocking):** it scans the commits of every pull request and every push to `master`. The second trigger also covers the GitHub App's direct tag-bump pushes.
- **Images:** the app workflow scans each built image before pushing it to ECR.
- **Validation:** `--validation` stays **off** everywhere.
- **Rules:** the default rules, plus one committed ignore file for reviewed false positives.

## Alternatives Considered
No other scanner was evaluated; betterleaks was chosen directly.

### Validation on
- Rejected: it sends secrets found in client code to provider APIs. That's a call for a person to make, not CI.

### CI scanning only, no pre-commit hook
- Rejected: CI catches a secret only after it has been pushed.

## Consequences
- **Exception:** this hook is the one exception to "no pre-commit hooks" ([ADR-0014](0014-ci-checks-and-roles.md)).
- **Later migration:** moving to v2 means migrating the config by hand once v2 is stable.
- **To verify:** the exact command for scanning staged changes in v1.10.1. Gitleaks v8, which betterleaks descends from, has one.
