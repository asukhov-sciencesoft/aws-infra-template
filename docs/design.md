# AWS infrastructure template: v1 design

**Status:** Agreed on 2026-11-26. This is what v1 builds. The reasons behind each choice are in [the ADRs](adr/).

## Goal

A production-grade AWS environment for a small project (a frontend, a backend and a PostgreSQL database) that new greenfield projects can start from. EKS runs the workloads, Flux deploys them from Git, and Terraform builds everything on AWS. Logging, monitoring and security practices are in place from the first apply.

## Scope of v1

- **One working repo** built from reusable modules. No generator yet ([ADR-0001](adr/0001-working-repo-of-reusable-modules.md)).
- **One environment, `dev`**, in one existing AWS account, reachable only from inside the VPC ([ADR-0002](adr/0002-one-internal-dev-environment.md), [ADR-0011](adr/0011-internal-nlb-and-api-endpoint.md)).
- **Fixed choices:** GitHub with GitHub Actions; PostgreSQL on RDS.
- **Switches:** `enable_valkey`, `enable_s3`, `size_tier` (S/M/L) ([ADR-0012](adr/0012-switches-and-size-tiers-in-terraform.md)).
- **Sample apps** so the template proves itself end to end:
  - **Frontend:** a static page served by nginx. It lists items stored in Postgres, has an "add item" form, and shows a status panel.
  - **Backend:** Go. It serves `/healthz`, `/metrics`, the items API, and `/api/status`, which checks Postgres (a query), Valkey (`PING`) and S3 (write, then read back a small object). Each shows as OK, failing or off.

### Done when

Starting from an empty AWS account and an empty GitHub org:

1. `bootstrap` → `infra` → `platform` apply, and the first image build succeeds.
2. Through `kubectl port-forward`, the frontend reads and writes items in Postgres via the backend, and the status panel is green for every enabled dependency.
3. A temporary pod inside the VPC gets HTTP 200 from the internal NLB.
4. Grafana shows dashboards, and a test alert fired by hand arrives by email.
5. Logs can be searched in Grafana.
6. `make destroy` removes `infra` and `platform`; [the wipe runbook](runbooks/wipe-account.md) also removes `bootstrap`.

## Repository layout

```
mise.toml, mise.lock    tool versions and their lockfile (ADR-0018)
.githooks/              betterleaks pre-commit hook (ADR-0017)
terraform/
  modules/              thin wrappers over pinned terraform-aws-modules,
                        plus our own: github-oidc, flux, alarms
    <module>/tests/     terraform test files run against the AWS Emulator (ADR-0015)
  bootstrap/            run once per account, locally, by an admin
  envs/dev/
    infra/              AWS resources                              (state 1)
    platform/           NodePool, Flux Operator, FluxInstance, cluster-vars  (state 2)
gitops/                 three layers, as in the marketplace repo (ADR-0019)
  clusters/dev/         entry point: system-apps, system-configs, services
  infrastructure/
    system-apps/        one Flux Kustomization per app, with dependsOn ordering
    system-configs/     ClusterSecretStore and the network-policy ConfigMap
    services/           one Flux Kustomization per service
  apps/<app>/
    base/               namespace, HelmRepository + HelmRelease or plain manifests
    overlays/dev/       ../../base plus patch-*.yaml
                        apps: external-secrets, victoria-metrics, victoria-logs,
                        frontend, backend, database-role Job
services/
  frontend/  backend/   sample app source + Dockerfiles
scripts/                emulator-test.sh, bootstrap.sh, destroy.sh
docs/                   this file, adr/, runbooks/
.github/workflows/
Makefile                bootstrap, plan, apply, test, destroy
README.md               quick start, teardown, adding an environment, architecture diagram
```

Adding `staging` later means copying `terraform/envs/dev/` and adding `gitops/clusters/staging/` plus `apps/<app>/overlays/staging/`.

## AWS resources (Terraform)

**`bootstrap/`** (once per account, from a laptop, with admin credentials and a `gh` login) creates:
- the Terraform state bucket, using S3's native locking (no DynamoDB table)
- the GitHub OIDC provider and the three CI roles ([ADR-0014](adr/0014-ci-checks-and-roles.md))
- the read-only Flux deploy key, with its private key stored in Secrets Manager
- the protection rule on `master` ([ADR-0008](adr/0008-protected-master-and-image-tag-commits.md))

**`envs/dev/infra/`** creates:
- **Network:**
  - VPC with CIDR `10.20.0.0/16` (a variable; pick one that doesn't overlap the client's VPN ranges) across 3 AZs
  - public subnets that hold only the NAT gateway (one in dev)
  - private subnets for the nodes
  - isolated subnets, with no internet route, for RDS and Valkey
  - an S3 gateway endpoint
- **EKS Auto Mode** ([ADR-0006](adr/0006-eks-auto-mode.md)):
  - public and private API endpoint, every call IAM-authenticated, with an allowed-IP list variable
  - upgrade policy `STANDARD`
  - audit and authenticator logs kept 14 days
  - access entries for the admin IAM roles
  - Pod Identity associations for every workload that calls AWS
- **RDS PostgreSQL:**
  - the newest major version, with minor upgrades applied automatically
  - single-AZ, 7 days of backups, no deletion protection, **no final snapshot in dev** *(user's choice, 2026-12-28)*
  - RDS manages the master password in Secrets Manager
  - IAM database authentication turned on
- **Valkey (optional):** a single node, TLS in transit, AUTH token in Secrets Manager.
- **S3 bucket (optional).**
- **ECR:** one repository per service. Tags are immutable; the last 30 images are kept and untagged images expire after 7 days.
- **Internal NLB:** one plain TCP :80 listener and an IP target group ([ADR-0011](adr/0011-internal-nlb-and-api-endpoint.md)).
- **Alerting and cost:**
  - one SNS topic with an email subscription
  - CloudWatch alarms that work even if the cluster is down: NLB unhealthy targets and RDS health
  - an AWS Budget that alerts the same topic

**`envs/dev/platform/`** creates:
- the custom `default` NodePool (before Flux; see the Kubernetes-side NodePool bullet)
- the Flux Operator (Helm) and a `FluxInstance` pinned to a Flux minor version, syncing `gitops/clusters/dev` ([ADR-0007](adr/0007-flux-operator.md))
- the `cluster-vars` ConfigMap that passes Terraform outputs to Flux ([ADR-0005](adr/0005-two-states-and-cluster-vars.md))

**Applies everywhere:**
- AWS-managed encryption keys
- region `eu-central-1` (a variable)
- names in the form `<project>-<env>-…`
- default tags: project, env, managed-by, repo

**Dev cost profile:** one NAT gateway, single-AZ RDS, a single Valkey node, Spot allowed. The high-availability settings exist only as module variables and stay untested until a prod environment is applied ([ADR-0002](adr/0002-one-internal-dev-environment.md)).

## Size tiers

| Tier | Peak RPS (rough) | Backend replicas (HPA min–max) | RDS | Valkey | NodePool CPU cap |
|---|---|---|---|---|---|
| S | up to ~50 | 2–4 | db.t4g.micro | cache.t4g.micro | 16 vCPU |
| M | ~50–300 | 2–8 | db.t4g.medium | cache.t4g.small | 32 vCPU |
| L | ~300–1000 | 3–16 | db.m7g.large | cache.m7g.large | 64 vCPU |

The frontend always runs 2 replicas, and every app has a PodDisruptionBudget. The RPS ranges are starting points: real sizing comes from load tests. Anything above L is outside the template.

## Kubernetes side (Flux)

- **Namespaces:** `frontend`, `backend`, `monitoring`, `external-secrets`, `metrics-server`, `flux-system`. Each lives in the `base/` of the app that owns it ([ADR-0019](adr/0019-flux-repository-layout.md)): `monitoring` in `victoria-metrics`, `frontend` and `backend` in their own apps.
- **Add-ons:**
  - External Secrets Operator, reading AWS Secrets Manager ([ADR-0009](adr/0009-secrets-and-database-auth.md))
  - `metrics-server`: Auto Mode ships no metrics API, and the HPA needs it
  - `victoria-metrics-k8s-stack`: single-node VictoriaMetrics, vmagent, vmalert, Alertmanager and Grafana
  - `victoria-logs-single` and `victoria-logs-collector`, storing on gp3 volumes ([ADR-0010](adr/0010-victoriametrics-observability.md))
- **Retention and dashboards:**
  - metrics kept 30 days, logs 7 days; no tracing in v1
  - the chart's default dashboards and alert rules, plus one app dashboard (request rate, errors, latency) kept as code
  - Flux failures alert through vmalert rules on Flux's metrics
- **Alert routing:** Alertmanager publishes to the SNS topic. The always-firing Watchdog alert goes nowhere.
- **NodePool:** amd64 and arm64, Spot and on-demand, with a CPU cap set by the tier. Our images are built for both architectures. Dev keeps nodes cheap: burstable `t` (for example `t3a.medium`, `t4g.medium`) alongside `c` and `m`, sizes `medium` and `large`, Spot preferred. Auto Mode won't launch anything with one vCPU or a nano/micro/small size, so 2 vCPU / 4 GiB is the floor. The built-in pools can't be edited, which is why this needs the custom pool. `platform` (Terraform) creates it before Flux, because with `general-purpose` off Flux's own pods need this pool to schedule. *(User's choice, 2026-12-08.)*
- **Apps** (the frontend and backend each have their own namespace):
  - **Frontend:** nginx, 2 replicas. It forwards `/api` to the backend. A `TargetGroupBinding` attaches its pods to the NLB's target group.
  - **Backend:** Go, scaled by an HPA sized from the tier, with a PodDisruptionBudget. It logs in to Postgres with short-lived IAM tokens.
  - **Database-role Job:** uses the master credentials once to create the least-privilege `app` role with the `rds_iam` grant. Its SQL is safe to re-run.
- **Hardening** ([ADR-0013](adr/0013-pod-security-baseline.md)):
  - Pod Security Admission at `restricted` on `frontend` and `backend`
  - deny-by-default NetworkPolicies with explicit allows
  - Pod Identity for all access to AWS
- **Access:**
  - `kubectl port-forward` for the frontend and for Grafana, which uses the admin password its chart generates
  - the internal NLB, reachable only from inside the VPC
  - the VPN or Zscaler setup, TLS, DNS and the Grafana login come later
- **Moving manifests between Flux Kustomizations:** when the old Kustomization is deleted, `prune: true` deletes what it applied, even if a new Kustomization already applies the same objects. Slice 3's layout change re-created the `monitoring` and `external-secrets` namespaces this way; the new Kustomizations recovered after one `retryInterval`. Before moving anything with data (PVCs, for example), first annotate the objects with `kustomize.toolkit.fluxcd.io/prune: disabled`, or set `prune: false` on the old Kustomization.
- **Load balancer and DNS facts:**
  - The target group carries the tag `eks:eks-cluster-name`; `infra` sets it.
  - The binding doesn't open the security group. Terraform owns the rule from the NLB's security group to the cluster primary security group on the pod port (8080). The AWS docs say Auto Mode doesn't support the binding's `spec.networking.ingress`.
  - Deleting the binding deregisters the pods, which drain for the target group's deregistration delay, and clears its finalizer `elbv2.eks.amazonaws.com/resources` at once. The target group itself stays.
  - Auto Mode serves DNS on the node at `172.20.0.10`, with no pods to select, so NetworkPolicies allow DNS by port with no `to`.
  - 2026-12-23, sandbox run: network policies from the `amazon-vpc-cni` ConfigMap were enforced on a node that existed before the ConfigMap, so no node replacement is needed. The AWS page is silent on this.
  - 2026-12-23, sandbox run: Auto Mode injects the `target-health.eks.amazonaws.com/<binding name>` readiness gate for a custom TargetGroupBinding when the namespace carries `eks.amazonaws.com/pod-readiness-gate-inject: enabled`, already on the first deploy. With the 10 s / 2-pass health check a new frontend pod went Ready about 40 s after creation, and a rollout through the NLB had no failed requests.
  - 2026-12-23, sandbox run: the port-only DNS rule works on Auto Mode. Names resolve from deny-by-default pods, and other egress is blocked.

## CI/CD (GitHub Actions)

Every job installs the tools pinned with mise ([ADR-0018](adr/0018-mise-and-renovate.md)).

**On pull requests:**
- betterleaks scans the PR's commits ([ADR-0017](adr/0017-betterleaks-secret-scanning.md))
- Terraform: `fmt -check`, `validate`, `tflint`, `trivy config`
- AWS Emulator tests: each module's `terraform test`, then a full `apply` and `destroy` of `bootstrap` and `envs/dev/infra` ([ADR-0015](adr/0015-aws-emulator-tests.md))
- `terraform plan` with `ci-plan`, posted as a PR comment
- `kustomize build` for each overlay, then `kubeconform`, including the add-ons' custom resources
- `go vet` and `go test`
- images built for amd64 and arm64 without pushing, then scanned: `trivy image` fails on fixable CRITICAL vulnerabilities, and betterleaks scans the image

**On `master`:**
- `terraform apply` with `ci-apply`, in the `dev` GitHub environment
- images built and pushed to ECR with `ci-ecr-push`, tagged with the git SHA
- the new tag committed into `gitops/apps/<app>/overlays/dev/` using a GitHub App token ([ADR-0008](adr/0008-protected-master-and-image-tag-commits.md))
- betterleaks scans the pushed commits

**Weekly:**
- self-hosted Renovate opens grouped PRs, including tool bumps in `mise.toml`, with a separate PR for the emulator pin
- nothing merges automatically

**Local:**
- `mise install` installs the pinned tools and switches on the betterleaks pre-commit hook
- `make test` runs the same emulator tests as CI

**Template versions:** the template is tagged `v0.x` so each project can record what it started from.

## Manual steps

1. Run `bootstrap` once, with AWS admin credentials and a `gh` login.
2. Create the GitHub App (used for tag bumps and Renovate), install it only on this repo, and store its ID and private key as Actions secrets.
3. Click the SNS subscription confirmation email.
4. After the first deploy, run `make images` and commit the new tags until slice 7's workflow exists, so ECR has images. Until then Flux reports image-pull errors.

## Parked for later

- A generator (copier template plus a thin Claude skill).
- Splitting the repo into infra, gitops and apps.
- Staging and prod environments.
- How the team reaches dev (VPN or Zscaler), plus TLS, DNS and the Grafana login.
- Tracing.
- GitLab, other database engines, Bitbucket and Jenkins.
- Account-level security services (CloudTrail, GuardDuty, Config, Security Hub), which belong to the account baseline.
- Infracost and a policy engine (Kyverno or similar).
- betterleaks v2, once it's stable.
- Slice 4b: backend egress to the Pod Identity agent (`169.254.170.23/32`, port 80) once it has a role.
- Slice 4b: ClusterSecretStore `conditions` limiting which namespaces may use it.
- Slice 4b: scope the External Secrets role's trust policy with the Pod Identity session tags (namespace, cluster name).
- Slice 8: re-check whether deleting the TargetGroupBinding deletes the target group (AWS docs say it does; the slice 3 spike saw it stay).

## Verify first in the build

| Assumption | Where it's checked |
|---|---|
| The Terraform AWS provider honours `AWS_ENDPOINT_URL` for every service we use when pointed at the emulator | Answered in slice 0: yes, except `aws_s3_bucket` — the provider reads bucket tags through S3 Control, which the emulator can't serve ([ADR-0015](adr/0015-aws-emulator-tests.md)) |
| Auto Mode nodes let `vlagent` read pod logs from the node's disk | sandbox AWS account |
| Auto Mode's `TargetGroupBinding` accepts a target group created by Terraform | Yes (slice 3 spike, 2026-12-22): it registered two pod IPs, healthy within 20s, and the NLB answered `200` from inside the VPC. Deleting the binding only deregistered the pods; the Terraform-owned target group stayed, and `infra` planned no changes afterwards |
| Auto Mode starts a node for a pending pod on the built-in pools | slice 2 |
| Alertmanager can publish to SNS using Pod Identity credentials | sandbox AWS account |
| Auto Mode replaces nodes at least every 21 days (figure from memory, not checked against current docs) | Yes: Auto Mode caps a node's lifetime at 21 days (`expireAfter` + `terminationGracePeriod`); the default `expireAfter` is 336h (14 days). Per the AWS docs, checked 2026-12-09 |
| betterleaks v1.10.1 can scan staged changes; `jdx/mise-action` installs from `mise.lock` | Answered in slice 0: yes, both |
| Renovate's `mise` manager refreshes `mise.lock` along with `mise.toml` | slice 7 |
| GitHub OIDC trust rules refuse `ci-apply`/`ci-ecr-push`/`dev` from a PR | slice 1b |

## Decisions

| ADR | Decision |
|---|---|
| [0001](adr/0001-working-repo-of-reusable-modules.md) | Deliver a working repo of reusable modules; defer the generator |
| [0002](adr/0002-one-internal-dev-environment.md) | Start with one internal-only dev environment on a cheap profile |
| [0003](adr/0003-single-repository.md) | Keep Terraform, GitOps and app source in one repository |
| [0004](adr/0004-terraform-thin-wrappers.md) | Terraform with thin wrappers over terraform-aws-modules |
| [0005](adr/0005-two-states-and-cluster-vars.md) | Two Terraform states per environment; `cluster-vars` handoff to Flux |
| [0006](adr/0006-eks-auto-mode.md) | EKS Auto Mode for nodes and core add-ons |
| [0007](adr/0007-flux-operator.md) | Install Flux with the Flux Operator and a read-only key |
| [0008](adr/0008-protected-master-and-image-tag-commits.md) | Protected `master`; CI commits image tags through a GitHub App |
| [0009](adr/0009-secrets-and-database-auth.md) | External Secrets Operator; IAM authentication for the database |
| [0010](adr/0010-victoriametrics-observability.md) | VictoriaMetrics and VictoriaLogs; alerts to one SNS topic |
| [0011](adr/0011-internal-nlb-and-api-endpoint.md) | Internal Terraform-owned NLB; IAM-guarded public API endpoint |
| [0012](adr/0012-switches-and-size-tiers-in-terraform.md) | Switches and size tiers live only in Terraform variables |
| [0013](adr/0013-pod-security-baseline.md) | Pod security baseline without a policy engine |
| [0014](adr/0014-ci-checks-and-roles.md) | CI checks and three least-privilege CI roles |
| [0015](adr/0015-aws-emulator-tests.md) | Test Terraform against the AWS Emulator |
| [0016](adr/0016-flox-and-renovate.md) | ~~Pin tools with Flox~~ (superseded by 0018) |
| [0017](adr/0017-betterleaks-secret-scanning.md) | Scan for secrets with betterleaks |
| [0018](adr/0018-mise-and-renovate.md) | Pin tools with mise; update dependencies with self-hosted Renovate |
| [0019](adr/0019-flux-repository-layout.md) | Lay out `gitops/` in three layers, like the marketplace repo |
