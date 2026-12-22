# Slice 3: `platform` and Flux — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `terraform/envs/dev/platform` (the custom NodePool, Flux through a new `flux` module, `cluster-vars`), the first `gitops/` tree, and the small `infra` changes they need. Then prove it on the sandbox cluster: Flux on Spot, a TargetGroupBinding spike, and a destroy and re-apply of `platform`.

**Architecture:**
- **`infra`** turns off the built-in `general-purpose` pool, gains `size_tier` (only the CPU cap so far) and tags the target group for Auto Mode.
- **`platform`** reads `infra`'s state and creates the NodePool first. Then the `flux` module creates, in order: the namespace, the deploy-key Secret, `cluster-vars`, the `flux-operator` chart, and the `flux-instance` chart, whose health check fails the apply if Flux can't sync.
- **Flux** follows `gitops/clusters/dev`. Its one Kustomization, `infrastructure`, creates the namespaces and reads `cluster-vars`.

**Tech Stack:**
- Terraform 1.17.2, providers `hashicorp/aws` `~> 6.74`, `hashicorp/kubernetes` `~> 3.6`, `hashicorp/helm` `~> 3.3`
- charts `flux-operator` and `flux-instance` 0.64.1, Flux `2.10.x`
- `kustomize` 5.8.3, `kubeconform` 0.8.0, mise, AWS Emulator 1.0.1031

**Spec:** [`docs/superpowers/specs/2026-12-08-slice-3-flux-platform-design.md`](../specs/2026-12-08-slice-3-flux-platform-design.md)

## Global Constraints

**Git and GitHub**
- Branch `slice-3-flux-platform` (exists; the spec is committed). `master` is protected: the work lands through a PR with green `secrets`, `lint` and `emulator-test` checks. Merging needs the user's go-ahead.
- **Never committed:** the AWS account ID, any IAM ARN, the alert email, the deploy key, any `account.auto.tfvars`, `*.tfstate`, `*_override.tf`.

**Tools**
- Run everything through `mise exec --`.
- Real-AWS steps also need `AWS_PROFILE=AI_default_env_for_devops` and `AWS_REGION=eu-central-1`.
- If the provider can't read the `aws login` credentials, run `eval "$(aws configure export-credentials --format env)"` first.
- `aws` is the system CLI (v2.36), not mise's.

**Terraform**
- Every `versions.tf` has `required_version = ">= 1.10"`. Only the providers a directory uses: `hashicorp/aws` `~> 6.74`, `hashicorp/kubernetes` `~> 3.6`, `hashicorp/helm` `~> 3.3`.
- Modules have no `provider` blocks and no `tags` inputs.
- Layout: `main.tf`, `variables.tf`, `outputs.tf` (only if something is output), `versions.tf`. Every variable and output has a `description`.
- Committed: `terraform/envs/dev/platform/.terraform.lock.hcl`. The module lock files are gitignored.
- Helm provider v3 syntax: `provider "helm" { kubernetes = { host = …, cluster_ca_certificate = …, token = … } }`.

**Emulator tests:** unchanged rules from slice 2. Every `*.tftest.hcl` starts with the `allowed_account_ids = ["000000000000"]` provider block. Test values: project `tpl`, account `000000000000`, admin `arn:aws:iam::000000000000:user/admin`, email `alerts@example.com`. The `flux` module and `platform` get **no** `*.tftest.hcl` (ADR-0015).

**trivy:** never raise the threshold or skip a directory. An accepted finding gets an inline `#trivy:ignore:<ID>` with a one-line reason.

**Pins:** Flux `2.10.x`; charts `0.64.1` from `oci://ghcr.io/controlplaneio-fluxcd/charts`; the CRD catalog for kubeconform at commit `b47880ea17febcd167ee477066b2dee882a5c37a`.

## Review Focus

1. **`platform` on a cluster with zero nodes and `general-purpose` off.** This is every fresh account. Expected: the NodePool exists before any Flux pod, and the apply finishes. Test: Task 6, Step 3 starts from `kubectl get nodes` empty, and Step 4 checks where Flux's pods landed.
2. **`cluster-vars` missing when Flux first syncs.** `postBuild.substituteFrom` fails without it, and the health check would then fail the apply. Expected: the ConfigMap is created before the `flux-instance` release. Test: Task 3 orders it with `depends_on`, and Task 6, Step 4 checks the `infrastructure` Kustomization is Ready on the first apply, with no retry.
3. **`flux_branch` pointing at a branch that's gone** after the squash-merge. Expected: harmless until the post-merge apply switches it back. Test: Task 7, Step 3 checks the `flux-system` GitRepository URL ref is `refs/heads/master` and Ready.
4. **A perpetual diff on the NodePool.** The API server fills defaults into `kubernetes_manifest` objects. Expected: a second plan shows no changes. Test: Task 6, Step 7 and Task 7, Step 4. If it shows a diff, set that field explicitly or add it to `computed_fields`.
5. **Secrets in the public repo.** That means the deploy key (it is in `platform` state only), the account ID or an ARN. Test: Task 4, Step 6 runs `git check-ignore` and `git grep`.

---

### Task 1: `infra` changes (pools, size tier, target-group tag, CA output)

**Files:**
- Modify: `terraform/modules/eks/{main,variables}.tf`, `terraform/modules/eks/tests/main.tftest.hcl`
- Modify: `terraform/modules/nlb/{main,variables}.tf`, `terraform/modules/nlb/tests/main.tftest.hcl`, `terraform/modules/nlb/tests/readback/main.tf`
- Modify: `terraform/envs/dev/infra/{main,variables,outputs}.tf`, `terraform/envs/dev/infra/terraform.tfvars`, `terraform/envs/dev/infra/tests/infra.tftest.hcl`

**Interfaces:**
- Produces:
  - `eks` variable `node_pools` (list(string), default `["system"]`)
  - `nlb` variable `cluster_name` (string; required)
  - `infra` variable `size_tier` (string, default none, validation `contains(["S","M","L"], …)`)
  - `infra` outputs `tier` (object `{ nodepool_cpu_limit = number }`) and `cluster_certificate_authority_data` (string)

- [ ] **Step 1: Write the failing tests**
  - `eks/tests/main.tftest.hcl`: change the `node_pools` assert to `toset(output.node_pools) == toset(["system"])`, message "Auto Mode must keep only the built-in system pool (general-purpose off, spec slice 3)."
  - `nlb/tests/readback/main.tf`: add output `tg_tags = data.aws_lb_target_group.this.tags`.
  - `nlb/tests/main.tftest.hcl`: the `apply` run passes `cluster_name = "tpl-dev"`. The readback asserts `output.tg_tags["eks:eks-cluster-name"] == "tpl-dev"`.
  - `infra/tests/infra.tftest.hcl`:
    - add `size_tier = "S"` to `variables`
    - in `apply`, assert `output.tier.nodepool_cpu_limit == 16` and `output.cluster_certificate_authority_data != ""`
    - add `run "rejects_bad_size_tier"`: `command = plan`, `size_tier = "XL"`, `expect_failures = [var.size_tier]`

- [ ] **Step 2: Run to verify they fail**

Run: `mise exec -- make test`
Expected: FAIL for `terraform/modules/eks`, `terraform/modules/nlb` and `terraform/envs/dev/infra` (node pools, missing variable/output).

- [ ] **Step 3: Implement**
  - `eks`: `compute_config.node_pools = var.node_pools`. Description: "Built-in Auto Mode pools; keep `system` on, since the `default` NodeClass the custom pool uses exists only while a built-in pool is enabled."
  - `nlb`: `target_groups.frontend.tags = { "eks:eks-cluster-name" = var.cluster_name }`, with a comment that Auto Mode's TargetGroupBinding needs this tag for IAM permission.
  - `infra`:
    - `local.tiers = { S = { nodepool_cpu_limit = 16 }, M = { nodepool_cpu_limit = 32 }, L = { nodepool_cpu_limit = 64 } }`, with a comment that slices 4 and 6 add RDS, Valkey and HPA fields
    - output `tier = local.tiers[var.size_tier]`
    - pass `cluster_name = module.eks.cluster_name` to `nlb`
    - output `cluster_certificate_authority_data` from the `eks` module
    - `terraform.tfvars` gains `size_tier = "S"`

- [ ] **Step 4: Run to verify they pass**

Run: `mise exec -- make test && mise exec -- make lint`
Expected: every directory `PASS`; lint clean.

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/eks terraform/modules/nlb terraform/envs/dev/infra
git commit -m "feat(infra): system pool only, size_tier CPU cap, TG tag for Auto Mode TargetGroupBinding"
```

### Task 2: `gitops/` tree and its lint

**Files:**
- Modify: `mise.toml`, `mise.lock`, `scripts/lint.sh`
- Create: `gitops/clusters/dev/{kustomization,infrastructure}.yaml`
- Create: `gitops/infrastructure/base/{kustomization,namespaces}.yaml`, `gitops/infrastructure/dev/kustomization.yaml`

**Interfaces:**
- Consumes: the GitRepository `flux-system` in `flux-system` (made by the `FluxInstance` in Task 3) and the ConfigMap `cluster-vars` (Task 3).
- Produces: the Flux Kustomization `infrastructure` (namespace `flux-system`), which Task 6 checks.

- [ ] **Step 1: Add the tools**

Run: `mise use kustomize@5.8.3 kubeconform@0.8.0 && mise lock --platform linux-x64,linux-arm64,macos-x64,macos-arm64`
Expected: both appear in `mise.toml`. `mise.lock` has entries for all four platforms, like the existing tools.

- [ ] **Step 2: Add the check to `scripts/lint.sh` (it fails: no `gitops/` yet)**

The check goes after the Terraform checks:
- it runs `kustomize build "$dir" | kubeconform -strict -summary -schema-location default -schema-location "$CATALOG"` for every directory under `gitops/` that holds a `kustomization.yaml`
- `CATALOG` is `https://raw.githubusercontent.com/datreeio/CRDs-catalog/b47880ea17febcd167ee477066b2dee882a5c37a/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json`
- if no directory is found, it exits non-zero with `lint: no kustomizations under gitops/`, so a moved tree can't silently skip the check

Run: `mise exec -- make lint` → Expected: FAIL with that message.

- [ ] **Step 3: Write the manifests**
  - `gitops/clusters/dev/infrastructure.yaml`: a `kustomize.toolkit.fluxcd.io/v1` `Kustomization`:
    - `infrastructure` in `flux-system`
    - `interval: 10m`, `retryInterval: 1m`, `timeout: 5m`
    - `path: ./gitops/infrastructure/dev`, `prune: true`, `wait: true`
    - `sourceRef: {kind: GitRepository, name: flux-system}`
    - `postBuild.substituteFrom: [{kind: ConfigMap, name: cluster-vars}]`
  - `gitops/clusters/dev/kustomization.yaml` lists it.
  - `gitops/infrastructure/base/namespaces.yaml` holds three Namespaces:
    - `app`, with labels `pod-security.kubernetes.io/{enforce,audit,warn}: restricted`
    - `monitoring` and `external-secrets`, with no PSA labels (a comment says why: the log collector needs host access)
  - `gitops/infrastructure/dev/kustomization.yaml`: `resources: [../base]`.

- [ ] **Step 4: Run lint, plus a one-off negative check**

Run: `mise exec -- make lint`
Expected: PASS. The kubeconform summary shows the Kustomization and three Namespaces valid, with 0 skipped.

One-off check, not committed: add `foo: bar` under the Kustomization's `spec`. `make lint` must FAIL on it. Revert.

- [ ] **Step 5: Commit**

```bash
git add mise.toml mise.lock scripts/lint.sh gitops
git commit -m "feat(gitops): dev entry point, infrastructure Kustomization with namespaces; kustomize+kubeconform in lint"
```

### Task 3: Module `flux`

**Files:**
- Create: `terraform/modules/flux/{main,variables,outputs,versions}.tf`

**Interfaces:**
- Produces: the module's inputs and outputs:

| Name | Type | Default | Notes |
|---|---|---|---|
| `git_url` | string | | `ssh://git@github.com/<owner>/<repo>.git` |
| `branch` | string | | |
| `path` | string | | for example `gitops/clusters/dev` |
| `ssh_identity` | string, `sensitive` | | private key, OpenSSH |
| `ssh_identity_pub` | string | | |
| `cluster_vars` | map(string) | | keys validated against `^[_A-Za-z][_A-Za-z0-9]*$` (Flux substitution rejects dashes) |
| `flux_version` | string | `"2.10.x"` | |
| `chart_version` | string | `"0.64.1"` | |
| output `namespace` | string | | always `flux-system` |

- [ ] **Step 1: Write the module**

Resources and order:
1. `kubernetes_namespace_v1` `flux-system`.
2. `kubernetes_secret_v1` `flux-system` with keys `identity`, `identity.pub` and `known_hosts`. `known_hosts` is a local holding these three lines, which are GitHub's published host keys (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints, checked 2026-12-08):
   ```
   github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
   github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
   github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
   ```
3. `kubernetes_config_map_v1` `cluster-vars`, `data = var.cluster_vars`.
4. `helm_release` `flux-operator`:
   - `repository = "oci://ghcr.io/controlplaneio-fluxcd/charts"`, `chart = "flux-operator"`, `version = var.chart_version`
   - namespace `flux-system`, `create_namespace = false`
   - `wait = true`
5. `helm_release` `flux-instance`: chart `flux-instance`, same repository and version.
   - `depends_on` the operator release, the Secret and the ConfigMap. That ordering is the fix for Review Focus 2.
   - `timeout = 600`
   - `values = [yamlencode(…)]` with:
     - `instance.distribution = { version = var.flux_version, registry = "ghcr.io/fluxcd" }`
     - `instance.cluster.type = "aws"`
     - `instance.sync = { kind = "GitRepository", url = var.git_url, ref = "refs/heads/${var.branch}", path = var.path, pullSecret = "flux-system" }`
     - `healthcheck.enabled = true`

A comment above the instance release: the chart is used instead of a raw `FluxInstance` because `kubernetes_manifest` can't plan a CR whose CRD the same apply creates. The health check (a post-install Job) makes the apply fail if Flux can't sync.

- [ ] **Step 2: Lint**

Run: `mise exec -- make lint`
Expected: PASS. `Validating terraform/modules/flux` succeeds; tflint and trivy are clean, or only accepted findings carry an inline ignore with a reason.

- [ ] **Step 3: Commit**

```bash
git add terraform/modules/flux
git commit -m "feat(flux): module installing Flux Operator and FluxInstance with deploy key and cluster-vars"
```

### Task 4: `envs/dev/platform`, Make targets and docs

**Files:**
- Create: `terraform/envs/dev/platform/{main,variables,versions}.tf`, `terraform.tfvars`, `.terraform.lock.hcl`
- Modify: `Makefile`, `README.md`, `docs/design.md`, `docs/adr/0005-two-states-and-cluster-vars.md`

**Interfaces:**
- Consumes:
  - `infra` outputs: `cluster_name`, `cluster_endpoint`, `cluster_certificate_authority_data`, `tier`, `vpc_id`, `target_group_arn`, `nlb_dns_name`, `alerts_topic_arn`, `ecr_repository_urls`
  - the `flux` module (Task 3)
  - Secrets Manager secret `<project>/flux-deploy-key`, JSON keys `identity` and `identity.pub` (bootstrap)
- Produces: variable `flux_branch` (string, default `"master"`, validation non-empty); the NodePool `default`; the `cluster-vars` keys `cluster_name`, `region`, `vpc_id`, `target_group_arn`, `nlb_dns_name`, `alerts_topic_arn`, `ecr_frontend_url`, `ecr_backend_url`.

- [ ] **Step 1: Write the root**
  - `versions.tf`:
    - S3 backend, key `envs/dev/platform/terraform.tfstate`, `use_lockfile = true`, `encrypt = true`
    - providers aws, kubernetes and helm at the versions in Global Constraints
  - `variables.tf`:
    - `project`, `region` (default `eu-central-1`), `github_owner`, `github_repo`
    - `aws_account_id`, with the same 12-digit validation as `infra`
    - `flux_branch`
  - `terraform.tfvars`: the same `project`, `github_owner` and `github_repo` as `infra`'s.
  - `main.tf`:
    - **providers:** `aws` with `allowed_account_ids` and the same `default_tags` as `infra`. `kubernetes` and `helm` use `host`, the CA (`base64decode`) and `token = data.aws_eks_cluster_auth.this.token`.
    - **`infra`'s state:** `data "terraform_remote_state" "infra"` (s3). Bucket and region are parsed from `../../../bootstrap/backend.hcl` with bootstrap's anchored regex.
    - **The deploy key:** `data "aws_secretsmanager_secret_version"` for `${var.project}/flux-deploy-key`, then `jsondecode`.
    - **`kubernetes_manifest` NodePool** (`karpenter.sh/v1`, name `default`):
      - `nodeClassRef = {group = "eks.amazonaws.com", kind = "NodeClass", name = "default"}`
      - requirements: `kubernetes.io/arch` In `[amd64, arm64]`; `karpenter.sh/capacity-type` In `[spot, on-demand]`; `eks.amazonaws.com/instance-category` In `[t, c, m]`; `eks.amazonaws.com/instance-size` In `[medium, large]`; `eks.amazonaws.com/instance-generation` Gt `"2"` (drops `t2`)
      - `limits.cpu = tier.nodepool_cpu_limit`
      - `disruption = {consolidationPolicy = "WhenEmptyOrUnderutilized", consolidateAfter = "1m"}`
    - **`module "flux"`**, with `depends_on = [kubernetes_manifest.nodepool]` and a comment: with `general-purpose` off, Flux's pods need this pool first.
      - `git_url = "ssh://git@github.com/${var.github_owner}/${var.github_repo}.git"`, `branch = var.flux_branch`, `path = "gitops/clusters/dev"`
      - the deploy-key halves
      - `cluster_vars` as listed under Produces; the ECR URLs come from `ecr_repository_urls["frontend"]` and `["backend"]`
- [ ] **Step 2: Lock file**

Run: `mise exec -- terraform -chdir=terraform/envs/dev/platform init -backend=false && mise exec -- terraform -chdir=terraform/envs/dev/platform providers lock -platform=linux_amd64 -platform=linux_arm64 -platform=darwin_amd64 -platform=darwin_arm64`
Expected: `.terraform.lock.hcl` lists aws, kubernetes and helm. Then `rm -rf terraform/envs/dev/platform/.terraform`.

- [ ] **Step 3: Make targets**

`plan` and `apply` run `infra`, then `platform`:
- each step: `init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl`, then the action
- each env gets its own `TF_DATA_DIR`, `$(CURDIR)/.tfdata/dev-infra` and `$(CURDIR)/.tfdata/dev-platform`

Keep the existing comment about why the data dir sits outside `terraform/`.

Run: `make -n plan`
Expected: four terraform commands, `infra` before `platform`, each with its data dir.

- [ ] **Step 4: Docs**
  - **`README.md`:**
    - `make plan/apply` now also cover `platform`
    - `platform` needs its own gitignored `account.auto.tfvars` with `aws_account_id`
    - on a fresh account the `platform` plan fails until `infra` is applied
    - `TF_VAR_flux_branch=<branch>` tests unmerged `gitops/` changes
    - `.tfdata/dev-platform` for hand-run terraform
  - **`docs/design.md`:**
    - the `envs/dev/platform/` list adds the NodePool
    - the layout comment for `gitops/infrastructure` drops "NodePool"
    - the Kubernetes-side NodePool bullet says it's created by `platform` (Terraform) before Flux, and why
    - the Verify-first "21 days" row is answered: "Yes: a 21-day cap; 14 days by default (`expireAfter: 336h`)", per the AWS docs (corrected 2026-12-09)
  - **ADR-0005:** in the Decision, `platform` also creates the custom NodePool. A Consequences line: Flux runs on that pool, so the pool must exist before Flux, and Terraform owns it.
- [ ] **Step 5: Lint and test**

Run: `mise exec -- make lint && mise exec -- make test`
Expected: both PASS. Lint validates `terraform/envs/dev/platform`. The test summary has no `platform` or `flux` entry.

- [ ] **Step 6: Secret check**

Run: `git check-ignore terraform/envs/dev/platform/account.auto.tfvars && ! git grep -nE '[0-9]{12}|arn:aws:iam::[0-9]|BEGIN OPENSSH' -- ':!*.lock.hcl' ':!mise.lock' | grep -v 000000000000`
Expected: the path is printed (ignored), and `git grep` prints nothing.

- [ ] **Step 7: Commit**

```bash
git add terraform/envs/dev/platform Makefile README.md docs/design.md docs/adr/0005-two-states-and-cluster-vars.md
git commit -m "feat(platform): NodePool, Flux and cluster-vars state; make plan/apply cover platform"
```

### Task 5: Pull request

- [ ] **Step 1:** Push and open the PR. Commit this plan first if it isn't committed yet (`docs: slice 3 plan`).
- [ ] **Step 2:** The PR body has:
  - the goal
  - ADR-0005, 0006, 0007 and 0012
  - "real-apply results to follow"
  - any trivy ignores added, with reasons
- [ ] **Step 3:** Wait for `secrets`, `lint` and `emulator-test` to be green. Fix and push until they are.

### Task 6: Real apply before the merge (sandbox; every apply needs the user's approval)

Spec steps 1–5.

- [ ] **Step 1:** The user creates `terraform/envs/dev/platform/account.auto.tfvars` with `aws_account_id`.
Run each env by hand with a saved plan, not `make apply`. Two reasons: the `platform` plan can only read `infra`'s new outputs once `infra` is applied, and the apply prompt needs a terminal. For `<env>` in `infra` and then `platform`, from the repo root:

```bash
export TF_DATA_DIR=$PWD/.tfdata/dev-<env>
mise exec -- terraform -chdir=terraform/envs/dev/<env> init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl
mise exec -- terraform -chdir=terraform/envs/dev/<env> plan -out="$TF_DATA_DIR/slice3.tfplan"
# show the user, wait for approval
mise exec -- terraform -chdir=terraform/envs/dev/<env> apply "$TF_DATA_DIR/slice3.tfplan"
```

The saved plan carries a 15-minute cluster token read at plan time. If more than about 5 minutes pass between `plan -out` and the approval, re-plan before applying.

- [ ] **Step 2:** `infra`. Expected plan: the `node_pools` change and the TG tag in place, plus the new outputs. Nothing is replaced. If the cluster or target group would be replaced, stop and report. Approve, then apply.
- [ ] **Step 3:** `kubectl get nodes` is empty; if `general-purpose` nodes exist, wait for them to drain. Then `platform` with `TF_VAR_flux_branch=slice-3-flux-platform` exported. Expected plan: the NodePool, namespace, Secret, ConfigMap and two releases. Approve, then apply.
- [ ] **Step 4: Flux checks.** Each must hold on the first apply:

  | Check | Expected |
  |---|---|
  | `kubectl -n flux-system get fluxinstance flux` | Ready |
  | `kubectl -n flux-system get kustomization infrastructure` | Ready |
  | `kubectl get ns app -o jsonpath='{.metadata.labels}'` | the three `restricted` labels |
  | `kubectl get ns monitoring external-secrets` | both exist |
  | `kubectl -n flux-system get pods -o wide` | each pod's node is in pool `default` and Spot (`kubectl get node -L karpenter.sh/nodepool,karpenter.sh/capacity-type`) |
  | nodes in `system` or `general-purpose` | none |

- [ ] **Step 5: Spike.** All by hand, in namespace `spike`:
  - Deploy `nginxinc/nginx-unprivileged` (port 8080) as a Deployment and Service.
  - Add a cluster-primary-SG ingress rule from the NLB SG on TCP 8080 with `aws ec2 authorize-security-group-ingress`. Note the rule ID.
  - Apply an `eks.amazonaws.com/v1` `TargetGroupBinding` with `targetType: ip`, `serviceRef` to the Service, and `targetGroupARN` taken from `kubectl -n flux-system get cm cluster-vars`.

  Record each of these:
  1. `aws elbv2 describe-target-health` shows the pod IPs healthy.
  2. `kubectl run curl --rm -it --image=curlimages/curl --restart=Never -- curl -s -o /dev/null -w '%{http_code}' http://<nlb_dns_name>` prints `200`.
  3. After `kubectl -n spike delete targetgroupbinding …`, record what happens to the target group (`aws elbv2 describe-target-groups --target-group-arns …`) and to the binding (does it hang on a finalizer? record the controller's events).

  **If the target group is deleted or changed, stop and report to the user.**

  Then revoke the SG rule by its ID, `kubectl delete ns spike`, and `make plan` for `infra` shows no changes.
- [ ] **Step 6: Record the results.**
  - `docs/design.md` Verify-first: the TargetGroupBinding row gets the answer.
  - Add a short "Notes for slice 4" under the Kubernetes side: the tag, the SG rule (NLB SG → cluster primary SG on the pod port), and how deletion behaves.
  - Commit (`docs: slice 3 spike results`) and push.
  - Write the results into the PR description, with no account ID.
- [ ] **Step 7:** A second `make plan` (with `TF_VAR_flux_branch=slice-3-flux-platform`) shows no changes in either state.

### Task 6b: Marketplace layout for `gitops/` (added 2026-12-22, before the merge)

Spec: "Change: marketplace layout (2026-12-22)" and the rewritten `gitops/` section. The cluster from Task 6 is still up, with Flux following the slice branch.

**Files:**
- Delete: `gitops/clusters/dev/infrastructure.yaml`, `gitops/infrastructure/base/`, `gitops/infrastructure/dev/`
- Create: `gitops/clusters/dev/system-apps.yaml`; Modify: `gitops/clusters/dev/kustomization.yaml` (lists `system-apps.yaml` only)
- Create: `gitops/infrastructure/system-apps/{kustomization,external-secrets,victoria-metrics}.yaml`
- Create, for each `<app>` in `external-secrets`, `victoria-metrics`: `gitops/apps/<app>/base/{kustomization,namespace}.yaml`, `gitops/apps/<app>/overlays/dev/kustomization.yaml`
- Modify: `docs/design.md` (Repository layout tree, the "Adding `staging`" line, a layout bullet under "Kubernetes side", the Decisions table), `docs/adr/0008-…` (tag bumps go to `gitops/apps/<app>/overlays/dev/`)
- Create: `docs/adr/0019-flux-repository-layout.md`

- [ ] **Step 1: Restructure.** Use the values in the spec's `gitops/` section.
  - The `monitoring` Namespace keeps its comment on why it has no Pod Security labels.
  - The `app` Namespace is dropped; slice 4 brings it back with frontend and backend.
- [ ] **Step 2: Lint.** Run `mise exec -- make lint`. Expected: PASS, with kubeconform valid for 6 directories:
  - `clusters/dev`
  - `infrastructure/system-apps`
  - each app's `base` and `overlays/dev`
- [ ] **Step 3: Docs.**
  - ADR-0019 records the three layers, option A, and what's kept from ADR-0005/0007 (format of ADR-0007).
  - Update design.md and ADR-0008 as listed above.
- [ ] **Step 4: Commit and push.** Commit `refactor(gitops): marketplace three-layer layout`, push, and wait for `secrets`, `lint` and `emulator-test` to pass.
- [ ] **Step 5: Live check.** The namespaces' UIDs from before the change are in `.tfdata/ns-before-layout.txt`. Flux polls the branch every minute; annotate the GitRepository with `reconcile.fluxcd.io/requestedAt` to hurry it. Then:

  | Check | Expected |
  |---|---|
  | `kubectl -n flux-system get kustomization` | `flux-system`, `system-apps`, `external-secrets` and `victoria-metrics` are Ready at the new commit; `infrastructure` is gone |
  | `kubectl get ns external-secrets monitoring -o custom-columns=…uid…,…owner label…` | Both are Active and owned by their app's Kustomization. Record whether the UIDs changed (handed over or re-created) |
  | `kubectl get ns app` | NotFound (pruned along with `infrastructure`) |
  | `TF_VAR_flux_branch=slice-3-flux-platform mise exec -- make plan` | `No changes.` for both states |

- [ ] **Step 6: Record.**
  - Add the results to the PR description, with no account ID.
  - From now on, Task 7, Step 2 uses this task's table in place of Task 6, Step 4's namespace and Kustomization rows.

### Task 7: After the merge (the user merges; every apply and destroy needs approval)

Spec steps 6–7.

- [ ] **Step 1:** `git switch master && git pull`. Run `terraform destroy` in `terraform/envs/dev/platform` with `TF_DATA_DIR=$PWD/.tfdata/dev-platform`, after the user approves.
  - Expected: it finishes on its own.
  - Record what's left: `kubectl get ns`, `kubectl get crd | grep fluxcd`, leftover finalizers.
  - Run the destroy right after the user approves: it uses the same 15-minute token.
  - The custom pool's node goes away (`kubectl get nodes`, and `aws ec2 describe-instances --include-managed-resources` shows it terminated).
- [ ] **Step 2:** Plan and apply `platform` as in Task 6 (saved plan, approval), with `TF_VAR_flux_branch` unset. Expected: Task 6, Step 4's placement checks and Task 6b, Step 5's Kustomization and namespace checks hold again.
- [ ] **Step 3:** `kubectl -n flux-system get gitrepository flux-system -o jsonpath='{.spec.ref}'` shows `master` (or `refs/heads/master`) and the GitRepository is Ready.
- [ ] **Step 4:** `mise exec -- make plan` shows no changes in either state.
- [ ] **Step 5:** Add steps 6–7's results to the PR description, including what the destroy left behind (for slice 8). Update the `slice-progress` memory.
