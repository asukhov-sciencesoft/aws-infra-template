# ADR-0018: Pin tools with mise; update dependencies with self-hosted Renovate

## Status
Accepted. Supersedes [ADR-0016](0016-flox-and-renovate.md).

## Date
2026-11-30

## Context
Laptops and CI must use the same tool versions, and every pinned version (tools, providers, modules, charts, Actions, images, the emulator) has to be kept up to date without anyone remembering to do it. Client code must not be read by third-party services we don't control.

ADR-0016 chose Flox. Since 2026-10-20, every Flox command that resolves packages (`flox install`, `flox upgrade`, and any re-lock, including the one a new platform triggers) needs a FloxHub account. Activating an existing lockfile doesn't, but anyone who changes a tool version, and the weekly upgrade job, would need an account with a vendor. We don't want tooling that requires a vendor account.

[mise](https://github.com/jdx/mise) (MIT license) downloads tools from their upstream releases, mostly through the [aqua](https://aquaproj.github.io/) registry. It needs no account. It reads version lists from a public mirror, and a GitHub token is optional: it's only needed if GitHub's anonymous rate limit is hit. On 2026-11-30, an anonymous `mise latest` resolved `terraform` 1.17.2, `tflint` 0.66.0, `trivy` 0.76.2, `betterleaks` 1.10.1 and `jq` 1.8.2.

## Decision
- **Tool versions:** a committed `mise.toml` and `mise.lock` at the repo root.
  - `mise.toml` pins **exact** versions. `mise.lock` adds each tool's download URL and checksum per platform.
  - The lockfile covers `linux-x64`, `linux-arm64`, `macos-x64` and `macos-arm64`, so teammates on Macs and Arm machines install from the lock.
  - `min_version` in `mise.toml` sets the oldest mise that may read the config.
  - Over time it pins `terraform`, `tflint`, `trivy`, `betterleaks`, `jq`, `kubeconform`, `kustomize`, `flux`, `kubectl`, `go` and `awscli`. Each joins in the slice that first uses it.
  - **Host prerequisites**, which mise doesn't provide: `mise` itself, `git`, `make`, `curl` and Docker. All are standard on developer machines and on GitHub's Ubuntu runners.
  - A `postinstall` hook in `mise.toml` runs `git config core.hooksPath .githooks`, so `mise install` also switches on the pre-commit hook ([ADR-0017](0017-betterleaks-secret-scanning.md)).
  - **Running tools:** with mise's shell activation, tools are on `PATH` inside the repo. Without it, prefix commands with `mise exec --`.
  - **CI:** every job uses `jdx/mise-action` with the mise version pinned. With a committed `mise.lock`, the action runs `mise install --locked`.
- **Dependency updates:** **Renovate, self-hosted**, as a weekly GitHub Actions job using the GitHub App's token ([ADR-0008](0008-protected-master-and-image-tag-commits.md)). It covers:
  - the tool versions in `mise.toml`, through Renovate's built-in `mise` manager
  - Terraform providers and modules
  - chart versions in Flux HelmReleases
  - GitHub Actions, Dockerfiles and Go modules
  - the emulator version, through a custom regex rule and always in a PR of its own
- **Nothing merges automatically.**

## Alternatives Considered

### Flox
- Pros: one environment for every tool, including `make` and `curl`. Activating a committed lockfile needs no account.
- Cons: changing or upgrading tools needs a FloxHub account. Renovate has no Flox manager, so upgrades would need a separate job holding a Flox token.
- Rejected; it was ADR-0016's choice.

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
- **One update path:** Renovate bumps tool versions like every other pin. The separate weekly `flox upgrade` job is gone.
- **Lockfile refresh:** a version bump in `mise.toml` also needs `mise.lock` refreshed (`mise lock`). Whether Renovate's `mise` manager does that is checked in slice 7. If it doesn't, the self-hosted Renovate runs `mise lock` as a post-upgrade task. A PR that bumps one without the other fails in CI, because `mise install --locked` rejects a stale lock.
- **Host tools:** `make`, `curl` and `git` come from the host rather than being pinned. The scripts use only their long-stable features.
- **Trust:** mise asks to trust a repo config that has hooks. Commands like `mise install` and `mise exec` trust the active config automatically when run in a terminal.
- **Emulator runtime:** the emulator isn't a mise tool. It runs from a Docker image ([ADR-0015](0015-aws-emulator-tests.md)).
