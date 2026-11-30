# ADR-0016: Pin tools with Flox; update dependencies with self-hosted Renovate

## Status
Superseded by [ADR-0018](0018-mise-and-renovate.md) on 2026-11-30: Flox now needs an account to resolve packages.

## Date
2026-11-26

## Context
Laptops and CI must use the same tool versions, and every pinned version (tools, providers, modules, charts, Actions, images, the emulator) has to be kept up to date without anyone remembering to do it. Client code must not be read by third-party services we don't control.

## Decision
- **Tool versions:** a [Flox](https://github.com/flox/flox) environment, with `.flox/env/manifest.toml` and its lockfile committed.
  - It pins `terraform`, `tflint`, `trivy`, `kubeconform`, `kustomize`, `flux`, `kubectl`, `go`, `awscli` and `betterleaks`.
  - The manifest uses minor-version ranges; the lockfile holds the exact versions.
  - `allow.unfree` is set, because nixpkgs marks Terraform (BSL-licensed) as unfree.
  - Every CI job runs inside the same environment through Flox's GitHub Actions. The README tells people to run `flox activate` first.
- **Dependency updates:** **Renovate, self-hosted**, as a weekly GitHub Actions job using the GitHub App's token ([ADR-0008](0008-protected-master-and-image-tag-commits.md)). It covers:
  - Terraform providers and modules
  - chart versions in Flux HelmReleases
  - GitHub Actions, Dockerfiles and Go modules
  - the emulator version, through a custom regex rule and always in a PR of its own
- **Flox updates:** the same weekly workflow runs `flox upgrade` and opens a PR when the lockfile changes.
- **Nothing merges automatically.**

## Alternatives Considered

### mise
- Pros: Renovate supports it directly.
- Not chosen: Flox was preferred.

### Nix flake
- Cons: assumes every teammate and client team uses Nix.
- Rejected.

### Dependabot
- Pros: built into GitHub.
- Cons: can't see Flux chart versions or the emulator pin, which are most of the platform's versions.
- Rejected.

### Renovate hosted by Mend
- Rejected: a third party would read client code.

## Consequences
- **Flox gap:** Renovate has no manager for Flox, hence the separate `flox upgrade` job. Jumping to a new tool minor or major version is a hand edit to the manifest.
- **Emulator runtime:** the emulator isn't in nixpkgs. It runs from a Docker image ([ADR-0015](0015-aws-emulator-tests.md)).
