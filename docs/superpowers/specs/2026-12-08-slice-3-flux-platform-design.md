# Slice 3: `platform` and Flux — design

**Status:** Approved by the user, 2026-12-08; builder check done. The `gitops/` layout was changed on 2026-12-22, before the merge; see [Change: marketplace layout](#change-marketplace-layout-2026-12-22). Part of the v1 build described in [`docs/design.md`](../../design.md). Follows [slice 2](2026-12-04-slice-2-infra-core-design.md).

## Why

Slice 2 left a running cluster with nothing on it. Everything after this (the apps in slice 4, observability in slice 5) reaches the cluster through Flux. Slice 3 builds the second Terraform state, `envs/dev/platform`, which installs Flux and hands it `infra`'s values. It also adds the cheap custom NodePool that every workload will run on, and hand-tests the one Auto Mode feature slice 4 depends on: binding pods to the Terraform-owned NLB target group.

Implements ADR-0005, 0006 (the NodePool), 0007 and 0012 (the tier's CPU cap only).

## Goals

1. **`terraform/envs/dev/platform/`:** a new state that creates the custom NodePool, installs Flux through the new `flux` module, and writes `cluster-vars`.
2. **`infra` changes:** only the built-in `system` pool stays on (`general-purpose` goes off); a `size_tier` variable whose tier table holds the NodePool CPU cap for now; the `eks:eks-cluster-name` tag on the target group.
3. **`gitops/`:** the Flux entry point `gitops/clusters/dev`, laid out like the user's marketplace repo (clusters → infrastructure wiring → apps). The first two apps, `external-secrets` and `victoria-metrics`, hold only their namespaces for now.
4. **Checks:** `make lint` also runs `kustomize build` and `kubeconform` over `gitops/`.
5. **Real apply on the sandbox cluster**, a TargetGroupBinding hand spike, and one destroy and re-apply of `platform`.

## Non-goals

- **External Secrets Operator, the apps, the `apps` Kustomization.** Slice 4.
- **Pod Identity associations.** With the workloads that need them (slices 4–5).
- **The Auto Mode network-policy ConfigMap.** Slice 4. Until then, the NetworkPolicies the `flux-instance` chart creates in `flux-system` aren't enforced.
- **The NLB → pod security-group rule and the frontend's TargetGroupBinding in Git.** Slice 4. The spike adds the rule by hand and removes it.
- **RDS, Valkey and HPA sizes in the tier table.** Slices 4 and 6 add them to the table this slice starts.
- **Plan/apply in CI, access entries for `ci-plan`/`ci-apply`, Renovate rules for the Flux pins.** Slice 7.
- **`make destroy`.** Slice 8. This slice proves a plain `terraform destroy` of `platform` once.
- **Emulator tests for `platform`.** ADR-0015 excludes the platform state; `make lint` still validates it.

## Anti-goals

Slice 3 is a failure, even if every check is green, when:

- **`platform` can't be applied to a cluster with no nodes and `general-purpose` off.** That's the fresh-account path; an apply that hangs waiting for Flux means the ordering is wrong.
- **A node from the `system` pool starts,** or Flux runs anywhere but the custom pool.
- **Flux can write to the repository,** or the deploy key stops being read-only.
- **The deploy key's private half, the account ID, an IAM ARN or the alert email lands in git.**
- **`terraform destroy` of `platform` can't finish on its own,** for example on a stuck finalizer. Slice 8 depends on it.
- **The spike leaves anything behind:** a hand-added security-group rule, the spike namespace, or drift that makes `infra`'s `make plan` show changes.

## Constraints and facts (checked 2026-12-08)

- **Pinned versions (latest today):** Flux 2.10.1, so the `FluxInstance` pins `2.10.x`; `flux-operator` and `flux-instance` charts 0.64.1 (from `oci://ghcr.io/controlplaneio-fluxcd/charts`); providers `hashicorp/helm` 3.3.0 and `hashicorp/kubernetes` 3.6.0; `kustomize` 5.8.3, `kubeconform` 0.8.0.
- **Live cluster:** the built-in `system` pool has the taint `CriticalAddonsOnly:NoSchedule` and allows only on-demand `c`/`m`/`r` instances. The `default` NodeClass exists. `nodepools.karpenter.sh/v1` and `targetgroupbindings.eks.amazonaws.com/v1` are installed.
- **The deadlock this design avoids:** with `general-purpose` off, Flux's five pods (the operator plus source, kustomize, helm and notification controllers) fit no pool unless the custom NodePool exists first. So Terraform creates the NodePool before Flux; Flux can't create the pool it needs to run on. *(User picked this over running Flux on the `system` pool, which would cost an always-on on-demand node.)*
- **The `default` NodeClass** is only provisioned while a built-in pool is enabled ([AWS docs](https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#_cluster_without_built_in_node_pools)). Keeping `system` on, unused, keeps it. An idle pool costs nothing.
- **Auto Mode instances:** burstable `t4g`/`t3`/`t3a`/`t2` are supported. Auto Mode never launches 1-vCPU, nano, micro or small sizes. When a pool allows both, Spot is preferred over on-demand. Nodes expire after 14 days by default (`expireAfter: 336h`), and Auto Mode caps a node's lifetime at 21 days; that answers the "21 days" row in design.md's Verify-first table (corrected 2026-12-09).
- **Auto Mode's TargetGroupBinding** ([AWS docs](https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-nlb.html)):
  - `apiVersion: eks.amazonaws.com/v1`, and `spec.targetType` is required.
  - The target group must carry the tag `eks:eks-cluster-name = <cluster>`, or the controller lacks IAM permission.
  - `spec.networking.ingress` isn't supported, so the NLB → pod security-group rule has to come from Terraform.
  - **"The controller will delete the target group when the TargetGroupBinding resource or the cluster is deleted."** ADR-0011 has Terraform owning that target group. The spike must find out what actually happens: AWS normally refuses to delete a target group a listener still uses.
- **Cluster login from Terraform:** the `aws_eks_cluster_auth` token lasts 15 minutes. It's enough for this state's applies, and needs no `aws` CLI (which still isn't in `mise.toml`).

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **B (chosen)** | Terraform creates the NodePool in `platform`, then installs Flux, which runs on the custom pool | No ordering gap and no extra node. The NodePool moves from Git to Terraform, reversing that part of slice 2's plan; the tier's CPU cap then comes straight from Terraform. |
| A | Flux tolerates `CriticalAddonsOnly` and runs on the `system` pool; the NodePool stays in Git | Keeps the earlier plan, but runs an always-on on-demand node for Flux alone (roughly $50–60 a month). |
| C | Keep `general-purpose` on until the custom pool exists | A two-step first apply; contradicts the user's choice to switch it off in the same change. |

The user picked B.

How Flux gets installed (explained to and accepted by the user): Terraform installs the two Helm charts, then Git drives everything. The `flux-instance` chart is used instead of a raw `FluxInstance` manifest because Terraform's Kubernetes provider can't plan a custom resource whose CRD the same apply creates.

## The design

### Files

```
terraform/modules/flux/            main.tf variables.tf outputs.tf versions.tf     (new; no tests, see Non-goals)
terraform/envs/dev/platform/       main.tf variables.tf outputs.tf versions.tf terraform.tfvars   (new)
terraform/modules/eks/             node_pools becomes a variable; its test follows
terraform/modules/nlb/             target-group tags input
terraform/envs/dev/infra/          size_tier, tier output, cluster CA output, TG tag, node_pools = ["system"]
gitops/clusters/dev/               system-apps.yaml (Flux Kustomization)
gitops/infrastructure/system-apps/ one Flux Kustomization per app
gitops/apps/<app>/base/            namespace (the chart comes in the app's own slice)
gitops/apps/<app>/overlays/dev/    kustomization.yaml -> ../../base
mise.toml, mise.lock               + kustomize, kubeconform
scripts/lint.sh                    + kustomize build | kubeconform
Makefile                           plan/apply run infra, then platform
docs/design.md, docs/adr/0005-…    NodePool now lives in platform
```

### `infra` changes

- **Built-in pools:** `system` only. The `eks` module takes `node_pools` as a variable, default `["system"]`. Its emulator test asserts the default.
- **`size_tier`:** a variable in `infra` (validation: `S`, `M` or `L`; `terraform.tfvars` sets `S`). A local tier table maps it to `{ nodepool_cpu_limit = 16 | 32 | 64 }`. An output `tier` exposes the chosen row. Slices 4 and 6 add RDS, Valkey and HPA fields to the same row. A rejection test covers the validation.
- **Target group tag:** `eks:eks-cluster-name = <cluster name>`, through a tags input on the `nlb` module. The emulator test asserts it.
- **Outputs:** add the cluster CA data, which `platform` needs for its providers.

### Module `flux`

Our own module (design.md lists `flux` among the three). Inputs: the Git URL, the branch, the path, the deploy key's private and public halves, the `cluster-vars` map, the Flux version (default `2.10.x`) and the chart version (default `0.64.1`).

- **Namespace** `flux-system`, created by the module so the Secret can go in before the charts.
- **Secret** `flux-system`: `identity`, `identity.pub`, `known_hosts`. `known_hosts` holds GitHub's published SSH host keys, kept as a constant in the module with a link to GitHub's docs page.
- **`helm_release` `flux-operator`:** chart pinned, waits for ready.
- **`helm_release` `flux-instance`:** depends on the operator. Values:
  - `distribution.version = 2.10.x`
  - `cluster.type = aws`
  - the default four components
  - `sync`: kind `GitRepository`, url `ssh://git@github.com/<owner>/<repo>.git`, ref `refs/heads/<branch>`, path `gitops/clusters/dev`, pullSecret `flux-system`
  - the chart's health check on, so `terraform apply` fails if Flux can't sync, instead of reporting success

### `terraform/envs/dev/platform/`

- **Backend:** S3, key `envs/dev/platform/terraform.tfstate`, bucket and region from `bootstrap/backend.hcl`, the same as `infra`.
- **Variables:**
  - `project`, `region`, `github_owner`, `github_repo` in the committed `terraform.tfvars`
  - `aws_account_id` in the gitignored `account.auto.tfvars`
  - `flux_branch`, the branch Flux follows: default `master`; set to a feature branch only to test unmerged `gitops/` changes *(user's choice, 2026-12-08)*
- **Reads:**
  - `infra`'s state through `terraform_remote_state`, with the bucket name parsed from `backend.hcl` as bootstrap does
  - the deploy key from Secrets Manager, by its bootstrap name `<project>/flux-deploy-key`
- **Providers:** `aws` with `allowed_account_ids` and default tags as in `infra`. `kubernetes` and `helm` get the endpoint and CA from `infra`'s outputs and a token from `aws_eks_cluster_auth`.
- **NodePool** `default`, as a `kubernetes_manifest` (`karpenter.sh/v1`):
  - `nodeClassRef`: the built-in `default` NodeClass
  - requirements: `kubernetes.io/arch` amd64 + arm64; `karpenter.sh/capacity-type` spot + on-demand; categories `t`, `c`, `m`; sizes `medium` and `large`; families limited to current generations (no `t2`)
  - `limits.cpu` = `tier.nodepool_cpu_limit`
  - disruption: consolidate when empty or underutilized
- **`module "flux"`** with `depends_on` the NodePool, so Flux's pods always have a pool.
- **`cluster-vars`** ConfigMap in `flux-system`. Keys in `snake_case` (Flux substitution rejects dashes): `cluster_name`, `region`, `vpc_id`, `target_group_arn`, `nlb_dns_name`, `alerts_topic_arn`, `ecr_frontend_url`, `ecr_backend_url`. `platform` passes the map to the `flux` module. The module creates the ConfigMap before the `flux-instance` chart, because the app Kustomizations fail without it and the chart's health check would then fail the apply. Never secrets (ADR-0005).

### `gitops/`

Three layers, as in the user's marketplace repo (see [the change below](#change-marketplace-layout-2026-12-22)):

- **Cluster entry point:** `gitops/clusters/dev/system-apps.yaml` is a Flux `Kustomization` `system-apps` in `flux-system`.
  - path `./gitops/infrastructure/system-apps`
  - `interval: 1h`, `retryInterval: 2m`, `timeout: 5m`, `prune: true`
  - source: the `flux-system` GitRepository the `FluxInstance` creates
- **Wiring:** `gitops/infrastructure/system-apps/` has one file per app, `<app>.yaml`, listed in its `kustomization.yaml`. Each is a Flux `Kustomization` named after the app, in `flux-system`.
  - path `./gitops/apps/<app>/overlays/dev`, same source
  - `interval: 1h`, `retryInterval: 2m`, `timeout: 5m`, `prune: true`, `wait: true`
  - `postBuild.substituteFrom` the `cluster-vars` ConfigMap, so later slices only add `${…}` references
  - ordering between apps uses `dependsOn` (none yet)
- **Apps:** `gitops/apps/<app>/base/` holds the app's namespace (and, from its own slice, its HelmRepository and HelmRelease). `gitops/apps/<app>/overlays/dev/` points at `../../base`, and later adds `patch-*.yaml` files.
  - `external-secrets` owns the `external-secrets` namespace.
  - `victoria-metrics` owns `monitoring`. It has no Pod Security labels, because the log collector needs host access.

### Checks

`scripts/lint.sh` runs `kustomize build` on every directory under `gitops/` that holds a `kustomization.yaml`, piped to `kubeconform -strict`. Flux's own types are validated against published schemas: the default location plus the community CRD catalog. `kustomize` and `kubeconform` join `mise.toml` with `mise.lock`.

### Make targets

`make plan` and `make apply` run `infra`, then `platform`, each with its own `TF_DATA_DIR` under `.tfdata/`. On a fresh account the `platform` plan fails until `infra` is applied, because there is no state to read. `make apply` doesn't hit this, since it applies `infra` first. The README says so.

### Real apply and spike

Each apply and destroy is approved by the user first. `gitops/` reaches `master` only when this PR merges, so the test runs in two parts *(user's choice, 2026-12-08)*.

**Before the merge, once the PR's checks pass,** Flux follows the slice branch:

1. The user fills in `terraform/envs/dev/platform/account.auto.tfvars`.
2. `TF_VAR_flux_branch=<slice branch> make apply`:
   - `infra` goes first: `general-purpose` goes off and the TG gets its tag
   - check that `kubectl get nodes` is empty
   - then `platform`
3. **Flux is up:**
   - `kubectl get fluxinstance -n flux-system` is Ready
   - the `system-apps`, `external-secrets` and `victoria-metrics` Kustomizations are Ready
   - the `external-secrets` and `monitoring` namespaces exist
   - Flux's pods run on a node whose `karpenter.sh/nodepool` is `default`, and it's Spot
   - no `system` or `general-purpose` node exists
4. **Spike** (throwaway, by hand, in a `spike` namespace):
   - an unprivileged nginx Deployment and Service on port 8080
   - a hand-added ingress rule on the cluster primary security group, from the NLB security group on TCP 8080
   - a TargetGroupBinding (`eks.amazonaws.com/v1`, `targetType: ip`) pointing at `target_group_arn` from `cluster-vars`

   Check: targets register and turn healthy, and a temporary pod inside the VPC gets HTTP 200 from the NLB's DNS name. Then delete the TargetGroupBinding and watch the target group:
   - Does Auto Mode try to delete it?
   - Does AWS refuse because the listener uses it?
   - Does the binding hang on a finalizer?

   Remove the rule and the namespace. `make plan` for `infra` must show no changes. **If Auto Mode deletes or damages the Terraform-owned target group, stop and bring it to the user:** ADR-0011's design depends on Terraform owning it.
5. The spike's answers go into `docs/design.md` on the slice branch, and the results into the PR description.

**After the merge,** Flux briefly fails to fetch the deleted branch, which does no harm:

6. **Destroy `platform` and apply again from `master`:**
   - `terraform destroy` of `platform` finishes on its own
   - the custom pool's node goes away
   - record what the Flux Operator leaves behind (the namespaces Flux applied, any stuck finalizers) for slice 8
   - `make apply` with the default `flux_branch` gets back to step 3's state, now following `master`
7. `make plan` shows no changes in either state.

The results go into the PR description, without the account ID. Steps 6–7 are added to it after the merge.

### Docs

- `docs/design.md`:
  - `platform` creates the NodePool too
  - the layout comment drops NodePool from `gitops/infrastructure`
  - Verify-first: the TargetGroupBinding row gets the spike's answer, and the "21 days" row gets the docs' answer (a 21-day cap, 14 days by default)
  - a short note on what slice 4 needs from the spike (the security-group rule, the tag, how deletion behaves)
- `docs/adr/0005-…`: `platform` also creates the NodePool, because Flux needs a node before it can apply anything. One line in the Decision and one in Consequences.
- `README.md`: a short note that `make plan/apply` now cover `platform`, and about `platform`'s `account.auto.tfvars`.

## Done when

1. `make lint` and `make test` pass locally and in CI.
2. The real-apply steps 1–7 pass, each apply and destroy approved by the user.
3. The spike's answers are in `docs/design.md`.
4. No account ID, IAM ARN, email or private key in git (`git grep` check).
5. The PR lists ADR-0005, 0006, 0007 and 0012.

## Left to the builder

- Exact NodePool requirement values within the rules above, and the consolidation timing.
- The spike's nginx image and test-pod image.
- Whether `cluster-vars` takes values from `infra`'s outputs directly or through locals.
- kubeconform schema-location details and how the catalog version is pinned.
- Assert wording.

## Calls made without asking

- `size_tier` arrives in this slice, ahead of slices 4 and 6, because the NodePool needs its CPU cap. Its table holds only that cap for now.
- The target-group tag goes into `infra` now, not in slice 4, because the AWS docs require it and the spike should test the real configuration.
- The NLB → pod security-group rule stays a hand-made spike step; slice 4 writes it in Terraform once the frontend's port is settled.
- The cluster token comes from `aws_eks_cluster_auth`, not an `exec` of the `aws` CLI.
- No `system-configs` or user-apps entry point until a later slice has something to put in it.
- `monitoring` gets no Pod Security Admission labels, because it will need a log collector with host access.
- `platform` gets one destroy and re-apply, like slice 2's `infra`, done after the merge so the re-apply also switches Flux to `master`.
- Destroying `platform` doesn't remove what Flux applied. Nothing is at stake in this slice; slice 8's `scripts/destroy.sh` removes Flux's workloads and waits before running `terraform destroy`, so storage volumes (slice 5) and the TargetGroupBinding (slice 4) don't outlive the cluster.
- GitHub's SSH host keys are a constant in the module, not fetched at plan time.

## Change: marketplace layout (2026-12-22)

**Why:** after the first real apply, the user asked for the same `gitops/` structure as their librepod marketplace repo, so all their projects look alike. That repo documents its layout as a blueprint (`docs/FLUX_ARCHITECTURE.md`) with three layers:
- `clusters/<name>/`: which paths to reconcile
- `infrastructure/system-apps/`: one wiring file per app, with its ordering
- `apps/<app>/{base,overlays}`: the manifests, each app's namespace included

**Approaches for the namespaces** (the only open choice):

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | Each namespace lives in the app that owns it, as in marketplace | Closest to marketplace, and it exercises the whole three-layer chain now. The `app` namespace and its `restricted` labels move to slice 4, with frontend and backend. |
| B | One shared `namespaces` app that every other app depends on | Keeps the Pod Security labels in one place. Deviates from marketplace. |

The user picked A.

**Kept from this repo's decisions, not copied from marketplace:**
- Flux syncs this Git repository through the Flux Operator (ADR-0007). Marketplace publishes cosign-signed OCI artifacts, and its non-local clusters use `flux bootstrap`.
- Variables come from `substituteFrom` the Terraform-made `cluster-vars` (ADR-0005), not from inline `substitute` values.
- The overlay is named after the environment (`dev`). Marketplace names it after its platform.
- There's no per-app `metadata.yaml` catalog.

**Calls made without asking:**
- The app that owns `monitoring` is named `victoria-metrics`. `victoria-logs` joins that namespace in slice 5.
- The `system-apps` entry point has no `postBuild`. Each app's Kustomization reads `cluster-vars` itself, instead of the parent passing values down as marketplace does.
- `system-configs` and the user-apps entry point are written down here only. They come with the first slice that needs them.
- Before the merge, the layout is tested on the live cluster by pushing to the branch. The old `infrastructure` Kustomization is pruned. Its namespaces either pass to the new Kustomizations or get re-created, which is harmless while they're empty. The result is recorded either way.
