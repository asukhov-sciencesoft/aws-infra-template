# Slice 4: External Secrets, system-configs and the sample apps — design

**Status:** Approved by the user, 2026-12-22; builder check done (nothing open). Part of the v1 build described in [`docs/design.md`](../../design.md). Follows [slice 3](2026-12-08-slice-3-flux-platform-design.md). Built by Sonnet subagents, one plan task at a time, reviewed by the controller session; the final whole-branch review runs on Opus *(user's choice)*.

## Why

Slice 3 left Flux running with two add-ons that are still only namespaces. Slice 4 puts the first real workloads on the cluster and proves the path a request takes: internal NLB → frontend (nginx) → backend (Go) → back with a 200. It also installs External Secrets Operator (ESO) and switches on NetworkPolicy enforcement, which every later slice relies on.

The database stays out *(user's choice: option A)*. The new and risky parts here are networking: the TargetGroupBinding, the NLB → pod security-group rule, and enforced network policies. Without Postgres in the same slice, a failure points at one of those.

Implements ADR-0009 (the ESO half only), ADR-0011 (the TargetGroupBinding), ADR-0012 (HPA fields of the tier table), ADR-0013 and ADR-0019 (`system-configs`, user apps).

## Goals

1. **ESO** installed by a HelmRelease, with a Pod Identity role (Terraform, `platform`) that can read only this environment's secrets. A ClusterSecretStore points it at AWS Secrets Manager.
2. **metrics-server** installed by a HelmRelease, so the backend's HPA works.
3. **`system-configs`:** a new Flux group after `system-apps`, holding the ClusterSecretStore and the Auto Mode network-policy ConfigMap. `system-apps` gets `wait: true`, so `system-configs` really waits for ESO's CRDs.
4. **`infra` changes:** the NLB → pod security-group rule; the backend's HPA min/max in the tier table; a `vpc_cidr` output.
5. **The sample apps' source:** `services/backend` (Go) and `services/frontend` (unprivileged nginx with one static page), each with a multi-arch Dockerfile, and `make images` to build and push them by hand until slice 7's CI exists.
6. **User apps in Git:** `backend` and `frontend` as two Flux apps, **each in its own namespace** *(user's choice)*, with Pod Security `restricted`, deny-by-default NetworkPolicies, PDBs, the backend's HPA and the frontend's TargetGroupBinding.
7. **Checks:** `go vet` and `go test` join `make lint` / `make test`.
8. **Real apply on the sandbox** and the end-to-end checks in [Done when](#done-when).

## Non-goals

- **RDS, IAM database auth, the database-role Job, the items list.** Slice 4b.
- **Valkey and the app S3 bucket.** Slice 6.
- **A Pod Identity role for the backend.** It calls nothing in AWS until 4b.
- **App metrics (`/metrics`), dashboards, alerts, and the NetworkPolicy allows for scraping.** Slice 5.
- **CI image build and push, the tag-commit bot, `trivy image`, image secret scanning.** Slice 7. Images are built and pushed from the user's machine.
- **TLS, DNS names, anything public.** Deferred by design.md.
- **`make destroy` removing the TargetGroupBinding first.** Slice 8 (already noted there).
- **Spreading replicas across nodes.** Dev runs on as few Spot nodes as possible; two replicas may share a node.

## Anti-goals

Slice 4 is a failure, even if every check is green, when:

- **Turning on NetworkPolicy enforcement breaks something already running:** Flux, ESO, metrics-server, or any Kustomization that was Ready before.
- **The policies exist but aren't enforced:** traffic they should block still gets through. Only a probe that is actually blocked proves enforcement.
- **A pod in `frontend` or `backend` would fail Pod Security `restricted`,** or either namespace lacks the `enforce` label.
- **The security-group rule is wider than** NLB security group → cluster primary security group, TCP 8080.
- **ESO's role can read a secret outside** `<project>-dev/`.
- **An image tag other than the git SHA,** `latest` anywhere, or an image that runs as root.
- **A Dockerfile that needs QEMU to build the other architecture.**
- **A secret, the account ID or an IAM ARN lands in git.**
- **Anything left over from the hand checks:** a test secret, a test namespace, a hand-added rule, or drift that makes `make plan` show changes.

## Constraints and facts (checked 2026-12-22 on the live cluster)

- **No metrics API.** `v1beta1.metrics.k8s.io` doesn't exist; Auto Mode doesn't ship metrics-server. An HPA on CPU would show `<unknown>` without it.
- **The `default` NodeClass** (used by the custom NodePool) has `networkPolicy: DefaultAllow` and `networkPolicyEventLogs: Disabled`. It stays that way: namespaces opt in to deny-by-default with their own policies. Built-in Auto Mode objects can't be edited.
- **Auto Mode serves DNS on the node.** There are no CoreDNS pods and no `kube-dns` Service in `kube-system`. A DNS allow rule that selects CoreDNS pods would select nothing. The builder must find what pods actually send DNS to (their `resolv.conf` nameserver) and how the network-policy agent treats it, then prove the rule with a probe.
- **Turning on enforcement:** Auto Mode reads the ConfigMap `amazon-vpc-cni` in `kube-system` with `enable-network-policy-controller: "true"` ([AWS docs](https://docs.aws.amazon.com/eks/latest/userguide/auto-net-pol.html)). It doesn't exist today (`kube-system` holds only three ConfigMaps, none of them this one), so Flux creates and owns it. The builder checks whether nodes that already exist need replacing before policies apply to them.
- **Policies that become enforced:** the `flux-instance` chart created four NetworkPolicies in `flux-system` (`allow-egress`, `allow-scraping`, `allow-webhooks`, `flux-operator-web`). They aren't enforced today; they will be after this slice.
- **The target group** (Terraform, `modules/nlb`): TCP, `target_type = "ip"`, port 80, TCP health check, tagged `eks:eks-cluster-name`. The listener is TCP :80. The NLB's security group accepts :80 from the VPC CIDR and sends anywhere in the VPC CIDR.
- **From the slice 3 spike:** Auto Mode's TargetGroupBinding is `eks.amazonaws.com/v1` with `spec.targetType` required; it doesn't open security groups (`spec.networking.ingress` is unsupported); deleting it deregisters targets and leaves the target group.
- **Source IPs at the pod:** for IP targets over TCP, NLB client-IP preservation is off by default, so pods see the NLB's private IPs, for traffic and health checks alike. The frontend's ingress allow is therefore the VPC CIDR on 8080. The builder confirms the target group attribute.
- **ESO credentials:** with no `auth` block, the AWS provider uses the controller pod's default credential chain, which picks up Pod Identity.
- **Secrets that don't exist yet:** no Secrets Manager entry exists in slice 4. The ClusterSecretStore's Ready status proves the credential chain, not the permission; the hand test in [Done when](#done-when) proves the permission. **Note for 4b:** RDS names its managed master secret `rds!db-…`, outside the `<project>-dev/` prefix, so 4b must widen ESO's policy to that one ARN.
- **Tools:** Go isn't in `mise.toml` yet (ADR-0018 puts it there). Docker with `buildx` comes from the host, not mise. `scripts/lint.sh` runs `kustomize build | kubeconform -strict` over every `kustomization.yaml` under `gitops/`, with the datreeio CRD catalog pinned to one commit.
- **ECR:** repositories `frontend` and `backend` exist with immutable tags; `cluster-vars` already carries `ecr_frontend_url`, `ecr_backend_url` and `target_group_arn`.

## Approaches considered

**Scope**

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | No database: prove NLB → nginx → Go alone; RDS and IAM auth follow in slice 4b | A smaller slice, and a failure points at one networking piece. ESO has no real consumer yet; a hand test proves it. |
| B | Everything design.md lists for slice 4, including RDS, IAM auth and the database-role Job | The full frontend → backend → Postgres path at once, about 10–12 tasks and one large PR; a failure has more places to hide. |

**Namespaces** (ADR-0019 says each namespace belongs to one app)

| | Approach | Trade-off |
|---|---|---|
| a | One `sample-app` folder holding both services and the `app` namespace | Simplest; both image tags land in one overlay, and a third service grows that folder. |
| b | `backend` owns the `app` namespace; `frontend` depends on it | One folder per service, lopsided ownership. |
| c | A small `app-namespace` app holds the namespace, labels, deny-by-default and DNS | Symmetric, but one extra app. |
| **d (chosen)** | **One namespace per service:** `backend` and `frontend`, each owned by its own app; `frontend` depends on `backend` | Matches ADR-0019 with no shared object. Each namespace repeats two small policies (deny-by-default, DNS), and frontend → backend crosses namespaces. |

## The design

### Files

```
terraform/envs/dev/infra/{main.tf,outputs.tf}            # SG rule, HPA fields, vpc_cidr output
terraform/envs/dev/platform/main.tf                       # ESO Pod Identity, new cluster-vars keys
gitops/clusters/dev/system-apps.yaml                      # + wait: true
gitops/clusters/dev/system-configs.yaml                   # new
gitops/clusters/dev/user-apps.yaml                        # new
gitops/infrastructure/system-apps/metrics-server.yaml     # new
gitops/infrastructure/system-configs/                     # ClusterSecretStore, network-policy ConfigMap
gitops/infrastructure/user-apps/{backend,frontend}.yaml   # new
gitops/apps/external-secrets/base/                        # + HelmRepository, HelmRelease
gitops/apps/metrics-server/{base,overlays/dev}/           # new
gitops/apps/{backend,frontend}/{base,overlays/dev}/       # new
services/backend/                                         # Go module, Dockerfile
services/frontend/                                        # nginx config template, index.html, Dockerfile
scripts/images.sh, Makefile (images target), mise.toml (go)
```

### `infra` changes

- **Security-group rule:** one ingress rule on the cluster primary security group, from the NLB's security group, TCP 8080, with a description. Both IDs are already in `infra`.
- **Tier table:** add `backend_hpa_min` and `backend_hpa_max` to each row: S 2/4, M 2/8, L 3/16 (ADR-0012). The `tier` output carries them.
- **Output `vpc_cidr`** from `module.vpc.vpc_cidr`.
- Existing `infra` tests keep passing; a test covers the rule if the emulator supports it, otherwise a documented skip (ADR-0015).

### `platform` changes

- **ESO Pod Identity:** an IAM role trusted by `pods.eks.amazonaws.com`, allowed `secretsmanager:GetSecretValue` and `secretsmanager:DescribeSecret` on `arn:aws:secretsmanager:<region>:<account>:secret:<project>-dev/*` only. A Pod Identity association binds it to service account `external-secrets` in namespace `external-secrets`, which must match the name the ESO chart gives its controller's service account.
- **`cluster-vars`** gains `vpc_cidr`, `backend_hpa_min` and `backend_hpa_max` (from `infra`'s outputs).

### `gitops/`: system apps and configs

- **`clusters/dev/system-apps.yaml`:** add `wait: true`. Its children are Flux Kustomizations, so it then waits for each to be Ready; `external-secrets` already has `wait: true` and waits for its HelmRelease.
- **ESO:** `apps/external-secrets/base` gains a HelmRepository and a HelmRelease (chart `external-secrets`, pinned exact, CRDs installed by the chart).
- **metrics-server:** `apps/metrics-server/{base,overlays/dev}` with its own `metrics-server` namespace *(my call: every app owns its namespace, ADR-0019)*, a HelmRepository and a HelmRelease (pinned exact); `infrastructure/system-apps/metrics-server.yaml` points at it with `wait: true`.
- **`clusters/dev/system-configs.yaml`:** Flux Kustomization `system-configs`, `dependsOn: system-apps`, path `./gitops/infrastructure/system-configs`, `prune: true`, `wait: true`, `substituteFrom` `cluster-vars`.
- **`infrastructure/system-configs/`:** plain manifests (no per-app overlay):
  - ClusterSecretStore `aws-secrets-manager`: provider AWS, service `SecretsManager`, region `${region}`, no `auth`.
  - ConfigMap `amazon-vpc-cni` in `kube-system` with `enable-network-policy-controller: "true"`.

### `gitops/`: user apps

- **`clusters/dev/user-apps.yaml`:** Flux Kustomization `user-apps`, `dependsOn: system-configs`, path `./gitops/infrastructure/user-apps`, `prune: true`.
- **`infrastructure/user-apps/backend.yaml`, `frontend.yaml`:** one Flux Kustomization each, pointing at `apps/<name>/overlays/dev`, `wait: true`, `substituteFrom` `cluster-vars`. `frontend` has `dependsOn: backend` *(user's choice)*.
- **Each `apps/<name>/base/`** holds plain manifests (no Helm chart): its namespace with Pod Security labels `enforce`, `audit` and `warn` at `restricted`; Deployment; Service (ClusterIP, port 8080); PDB (`minAvailable: 1`); NetworkPolicies. The Deployment's image is a bare name (`backend`, `frontend`).
- **Each `apps/<name>/overlays/dev/kustomization.yaml`** sets the image with kustomize's `images:` field: `newName: ${ecr_<name>_url}` (Flux substitutes it after the build) and `newTag: <git SHA>`. Only `newTag` changes when a new image ships; that's the line slice 7's CI will commit (ADR-0008).
- **Pod spec, both apps:** 2 replicas (the backend's HPA owns its count), `runAsNonRoot`, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, all capabilities dropped, `readOnlyRootFilesystem: true` (an `emptyDir` where a process must write), `automountServiceAccountToken: false`, small CPU/memory requests and a memory limit, readiness and liveness probes on `/healthz`.
- **Backend:** HPA `autoscaling/v2`, CPU utilization target, `minReplicas: ${backend_hpa_min}`, `maxReplicas: ${backend_hpa_max}`.
- **Frontend:** Deployment env `BACKEND_URL=http://backend.backend.svc.cluster.local:8080`; TargetGroupBinding (`eks.amazonaws.com/v1`) with `targetGroupARN: ${target_group_arn}`, `targetType: ip`, `serviceRef` frontend:8080.
- **NetworkPolicies** (ADR-0013, adapted to one namespace per service):
  - each namespace: deny all ingress and egress by default; allow DNS egress (shape per the DNS fact above)
  - `backend`: allow ingress on 8080 from pods in namespace `frontend` (namespace selector on `kubernetes.io/metadata.name`)
  - `frontend`: allow egress to namespace `backend` on 8080; allow ingress on 8080 from `${vpc_cidr}` (the NLB and its health checks)
  - kubelet probes must keep working under deny-by-default; the builder proves it (pods Ready)

### Backend (`services/backend`)

- Go, standard library only (`net/http`, `log/slog`). Listens on `:8080`.
- `GET /healthz` → 200.
- `GET /api/status` → JSON `{"postgres": "...", "valkey": "...", "s3": "..."}`. Each value comes from an env var (`POSTGRES_ENDPOINT`, `VALKEY_ENDPOINT`, `S3_BUCKET`): empty or unset → `"off"`, otherwise `"configured"` *(my call: 4b and 6 replace `"configured"` with a real check)*. Slice 4's manifests set none of them, so all three read `"off"`.
- JSON logs to stdout, one line per request (method, path, status, duration). Graceful shutdown on SIGTERM.
- Unit tests for both handlers with `net/http/httptest`.
- Dockerfile: build stage `FROM --platform=$BUILDPLATFORM golang:<pinned>`, cross-compiled with `TARGETOS`/`TARGETARCH`, `CGO_ENABLED=0`; final stage `gcr.io/distroless/static-debian12:nonroot` (pinned). No `RUN` in the final stage, so no QEMU.

### Frontend (`services/frontend`)

- `nginxinc/nginx-unprivileged` (pinned, listens on 8080) with no `RUN` in the image's build.
- nginx config from a template the image renders at start (the image's built-in `envsubst` templates): proxy `/api/` to `${BACKEND_URL}`; `/healthz` answered by nginx itself; everything else serves `index.html`. With `readOnlyRootFilesystem`, the rendered config and nginx's temp files go to `emptyDir` mounts.
- `index.html`: one plain HTML page with a little inline JavaScript that fetches `/api/status` and shows each dependency's state. No framework, no build step; semantic HTML.

### `make images`

`scripts/images.sh`, called by `make images`:
- refuses to run with uncommitted changes, because the tag must match the commit
- tag = `git rev-parse --short=12 HEAD`
- reads the ECR URLs from `infra`'s Terraform output, logs Docker in to ECR
- for each service: skips it if that tag already exists in ECR (tags are immutable), otherwise `docker buildx build --platform linux/amd64,linux/arm64 --push`
- writes the new tag into each overlay's `newTag`; the user reviews and commits it

### Checks

- `go` joins `mise.toml` (pinned, ADR-0018).
- `make lint` adds `go vet` and a `gofmt` check for `services/backend`; `make test` adds `go test`. CI already runs both targets.
- `kustomize build | kubeconform` covers the new `gitops/` directories automatically; the builder handles CRDs the pinned catalog lacks (for example the TargetGroupBinding).

### Docs

- `docs/design.md`: namespaces become `frontend`, `backend`, `monitoring`, `external-secrets`, `metrics-server`, `flux-system`; metrics-server added under Add-ons; "Notes for slice 4" become facts; DNS-on-the-node fact; `make images` under Manual steps (until slice 7).
- ADR-0013 and ADR-0019: a dated line replacing the single `app` namespace with one namespace per service. ADR-0009: the Job runs in `backend` *(my call: amend in place rather than a new ADR)*.

## Done when

On the sandbox, with Flux following the branch (`TF_VAR_flux_branch=slice-4-apps`), and every apply approved by the user first:

1. `make lint` and `make test` pass.
2. `infra` and `platform` applied; a second `make plan` shows no changes in either.
3. Images pushed by `make images`, tags committed; every Flux Kustomization Ready.
4. `kubectl top nodes` works; the backend HPA shows a CPU reading, not `<unknown>`.
5. ClusterSecretStore Ready. Hand test: a temporary secret under `<project>-dev/` syncs into a temporary ExternalSecret; one outside the prefix fails with AccessDenied; both secrets and the test namespace deleted afterwards.
6. From a temporary pod in the VPC: `curl http://<nlb_dns_name>/` returns 200 and the page; `/api/status` returns all three `"off"`.
7. Enforcement proven: from a pod outside `frontend`, a direct request to the backend Service times out; a backend pod can't reach the internet. Flux, ESO and metrics-server stay Ready.
8. A privileged pod is rejected in both namespaces (`kubectl run --dry-run=server`).
9. Nothing from the hand checks left behind.
10. After the merge: `platform` re-applied with `flux_branch` back at master (as in slice 3's Task 7), Flux Ready at master.

## Left to the builder

- Exact pinned versions (latest stable at build time): the ESO and metrics-server charts, Go, the `golang`, `distroless` and `nginx-unprivileged` images.
- Whether the ESO Pod Identity role goes through a thin wrapper in `terraform/modules/` (the house pattern for upstream modules) or plain resources in `platform`; follow what the repo does for similar single-use resources.
- The DNS NetworkPolicy's exact shape, once the live check shows where DNS goes.
- How `kubeconform` handles CRDs missing from the catalog, and the HPA's `${backend_hpa_min}`/`${backend_hpa_max}` in integer fields, which `-strict` rejects before Flux substitutes them (for example, the lint step substitutes dummy values first).
- nginx needs no `resolver` directive as long as the rendered config's `proxy_pass` is a literal URL (it resolves once at start, and a Service's ClusterIP doesn't change); a `proxy_pass` with an nginx variable would need one.
- Whether nodes need replacing after enforcement is switched on, and how the runbook does it.
- Resource requests, the HPA's CPU target, probe timings.

## Calls made without asking

- metrics-server via Flux in its own namespace, not as an EKS add-on: same pattern and Renovate path as the other charts.
- `make images` writes the overlay tag; the user commits it.
- Short (12-character) SHA tags.
- Backend reports `"configured"` for a non-empty endpoint until real checks arrive.
- Frontend reaches the backend through an env var rendered into the nginx config, so the image doesn't hard-code a namespace.
- ADRs amended in place, no new ADR for per-service namespaces.
- No replica spreading in dev.

## Change: `user-apps` renamed to `services` (2026-12-23)

- Why: "user apps" comes from marketplace, where users install apps. Here the group holds the project's own services, built from `services/`.
- What changed: `gitops/clusters/dev/user-apps.yaml` is now `services.yaml`, the Kustomization is named `services`, and `gitops/infrastructure/user-apps/` is now `services/`.
- It lands as two commits: `prune: false` on `user-apps` first, then the rename, so deleting `user-apps` leaves `backend` and `frontend` in place for `services` to adopt.
