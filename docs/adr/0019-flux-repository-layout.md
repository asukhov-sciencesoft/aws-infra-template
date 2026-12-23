# ADR-0019: Lay out `gitops/` in three layers, like the marketplace repo

## Status
Accepted

## Date
2026-12-22

## Context
The user runs Flux in other projects too. Their librepod marketplace repo has a layout they consider battle-tested and document as a blueprint. They want every project to share it, so moving between repos costs nothing.

Slice 3's first `gitops/` tree grouped add-ons under `infrastructure/{base,dev}` and kept every namespace in one file.

## Decision
`gitops/` has three layers:
- **`clusters/<env>/`:** the entry point that the FluxInstance syncs. It holds one Flux Kustomization per group: `system-apps`, `system-configs` and `services`.
- **`infrastructure/system-apps/`:** one file per app. Each is a Flux Kustomization named after the app, pointing at `apps/<app>/overlays/<env>`, with `dependsOn` for ordering. Each app reads `cluster-vars` itself.
- **`apps/<app>/`:** `base/` holds the app's namespace, HelmRepository and HelmRelease. `overlays/<env>/` adds `patch-*.yaml` files.

Every namespace belongs to the app that owns it. The `app` namespace arrives with frontend and backend in slice 4.

These parts of marketplace aren't copied, because this repo decided otherwise:
- **OCI artifacts and `flux bootstrap`:** marketplace publishes cosign-signed OCI artifacts and installs Flux with `flux bootstrap`. Here Flux syncs this Git repository through the Flux Operator ([ADR-0007](0007-flux-operator.md)).
- **Variables:** marketplace writes them inline with `substitute`. Here they come from the Terraform-made `cluster-vars` ConfigMap ([ADR-0005](0005-two-states-and-cluster-vars.md)).
- **Overlay name:** marketplace names overlays after its platform. Here they're named after the environment (`dev`).
- **The `metadata.yaml` catalog:** left out.
- **Group name:** marketplace's user-apps group is `services` here, because nobody installs apps in this setup.

## Alternatives Considered

### Keep the first layout (`infrastructure/{base,dev}`)
- Pros: already built and tested.
- Cons: differs from the user's other projects.
- Rejected.

### Marketplace layout with one shared `namespaces` app
- Pros: the Pod Security labels stay in one file.
- Cons: deviates from marketplace, where each app owns its namespace.
- Rejected.

## Consequences
- Adding an add-on means adding `apps/<name>/` plus one file in `infrastructure/system-apps/`.
- Adding an environment means copying `clusters/dev/` and adding `<env>` overlays.
- CI's image-tag commits go to `gitops/apps/<app>/overlays/dev/` ([ADR-0008](0008-protected-master-and-image-tag-commits.md)).
- Each namespace's Pod Security labels live with its app ([ADR-0013](0013-pod-security-baseline.md)).

Update 2026-12-22: one namespace per service (`frontend`, `backend`) replaces `app`, by the user's choice. The allow list now reads NLB → frontend, frontend → backend, DNS.
Update 2026-12-23: the group marketplace calls user apps is named `services` here, by the user's choice. Nobody installs apps in this setup; the group holds the project's own services, built from `services/`.
