# Slice 2: `infra` core — design

**Status:** Draft, 2026-12-04; builder check done, user answered the real-destroy question. Part of the v1 build described in [`docs/design.md`](../../design.md). Follows [slice 1](2026-11-30-slice-1-bootstrap-design.md).

## Why

Everything after this runs on the cluster: Flux (slice 3), the apps (slice 4), observability (slice 5). Slice 2 builds the first real `envs/dev/infra` state, the AWS resources that cluster stands on:

- the VPC ([design](../../design.md#aws-resources-terraform))
- EKS Auto Mode ([ADR-0006](../../adr/0006-eks-auto-mode.md))
- the internal NLB and its target group ([ADR-0011](../../adr/0011-internal-nlb-and-api-endpoint.md))
- the SNS alert topic
- the ECR repositories (the earlier build-order table had them in slice 1; slice 1's spec deferred them here)

Implements ADR-0002, 0004, 0006, 0011 (the parts listed below).

## Goals

1. **Modules:** `terraform/modules/{vpc,eks,ecr,nlb}`, each a thin wrapper over a pinned terraform-aws-modules module ([ADR-0004](../../adr/0004-terraform-thin-wrappers.md)), each with emulator tests.
2. **`terraform/envs/dev/infra/`:** wires the modules together, plus the SNS topic, with its state in the bootstrap bucket.
3. **Emulator:** every PR applies and destroys `envs/dev/infra` in full ([ADR-0015](../../adr/0015-aws-emulator-tests.md)). `terraform/emulator-smoke/` is deleted, as slice 0 promised.
4. **Real apply on the sandbox account**, approved by the user, then: `kubectl` works through the user's access entry, a test pod gets scheduled, and Auto Mode starts a node for it.

## Non-goals

- **The custom NodePool.** It's a Kubernetes object, and ADR-0005 keeps the Kubernetes provider out of `infra`. Slice 2 runs on Auto Mode's built-in `general-purpose` and `system` pools. The custom pool (amd64 + arm64, Spot + on-demand, CPU cap from the tier) arrives through Flux in `gitops/infrastructure`, and the built-in `general-purpose` pool is switched off in that same change. *(User's choice, 2026-12-04.)*
- **Access entries for `ci-plan` and `ci-apply`.** Slice 7, once the plan/apply workflows show what each needs (for example, whether a Helm plan must read secrets).
- **Pod Identity associations.** Each comes with the workload that needs it (slices 4–5).
- **The Auto Mode network policy ConfigMap** (ADR-0006, ADR-0013). That's Kubernetes-side; slice 4.
- **RDS, Valkey, the app S3 bucket, size tiers.** Slices 4 and 6. Slice 2 adds no `size_tier` variable.
- **CloudWatch alarms, the Budget, the `alarms` module.** Slice 5. The SNS topic moves into the `alarms` module then.
- **`cluster-vars` and anything in `envs/dev/platform`.** Slice 3.
- **Plan/apply in CI.** Slice 7. Applies stay local with admin credentials.
- **`make destroy`.** Slice 8. Until then the wipe runbook's "newest first" step covers `infra`, and this slice proves a plain `terraform destroy` of `infra` once on real AWS.

## Anti-goals

Slice 2 is a failure, even if every check is green, when:

- **A test reaches real AWS.**
- **The account ID, the user's IAM ARN or the alert email lands in the public repo.**
- **`terraform destroy` of `infra` can't finish on its own,** for example because an ECR repo holds images or the NLB has deletion protection on. Slice 8's `make destroy` depends on this.
- **The cluster ends up on extended support pricing,** or on a version EKS no longer offers standard support for.
- **RDS or Valkey subnets get a route to the internet.**

## Constraints and facts (checked 2026-12-04)

- **Pinned versions (latest on the registry today):** `terraform-aws-modules/vpc/aws` 6.9.0, `eks/aws` 21.30.2, `ecr/aws` 3.2.1, `alb/aws` 10.5.1 (it builds NLBs too). AWS provider stays `~> 6.74`.
- **The user's `aws login` identity is an IAM user**, not a role (`arn:aws:iam::<account>:user/<email>`). Access entries accept user ARNs, so the admin variable takes any IAM principal ARN.
- **Auto Mode starts nodes only for pending pods.** On an empty cluster, `kubectl get nodes` returns nothing; that is not a failure.
- **CloudWatch alarms and Budgets can't publish to an SNS topic encrypted with the AWS-managed `aws/sns` key.** That key's policy can't be edited to let those services in, and design.md rules out customer-managed keys in v1. So the topic is unencrypted, with a documented `trivy` ignore.
- **Sandbox account:** only the default VPC (`172.31.0.0/16`) exists in eu-central-1, so `10.20.0.0/16` doesn't overlap. No EKS clusters exist. An org SCP limits regions (found in 1b).
- **`awscli` is not in `mise.toml` yet,** although slice 1's spec said it would be added in 1b. The workstation uses the system `aws` 2.36. `kubectl` isn't pinned either.
- **Emulated EKS** creates the cluster record but runs nothing ([ADR-0015](../../adr/0015-aws-emulator-tests.md)). Emulator tests prove wiring only; the real apply proves the cluster works.
- **Cost if left running:** about $73 a month for the EKS control plane, $35 for the NAT gateway and $18 for the NLB, before nodes. Auto Mode nodes cost only while pods run on them.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| **1 (chosen)** | One thin wrapper per piece (`vpc`, `eks`, `ecr`, `nlb`); the env wires them; SNS stays two plain resources in the env until slice 5's `alarms` module | Follows ADR-0004 and slice 1's `s3-bucket`. One test per module, so an emulator gap in one service gets a skip without blocking the rest. |
| 2 | One combined `modules/infra-core` | Staging becomes one module call, but it's one big module and one big test. One emulator gap blocks everything, and RDS/Valkey would pile into it later. |
| 3 | Plain resources for NLB, ECR and SNS in the env | Least code today, but ADR-0004 rejected it, and ECR's lifecycle rules would be copied into every env. |

The user picked 1.

## The design

### Files

```
terraform/modules/vpc/        main.tf variables.tf outputs.tf versions.tf tests/
terraform/modules/eks/        (same)
terraform/modules/ecr/        (same)
terraform/modules/nlb/        (same)
terraform/envs/dev/infra/     main.tf variables.tf outputs.tf versions.tf terraform.tfvars tests/
terraform/emulator-smoke/     deleted
mise.toml, mise.lock          + awscli, kubectl
Makefile                      + plan, apply
scripts/lint.sh               drop the emulator-smoke skip
.gitignore                    account.auto.tfvars ignored everywhere, not only in bootstrap
```

### Module `vpc`

Wraps `vpc` 6.9.0.

- Inputs: `name`, `cidr` (default `10.20.0.0/16`), `azs` (3 of them), `single_nat_gateway` (default `true`; the HA setting exists only as a variable, per ADR-0002).
- Subnets, carved from `cidr` in the wrapper:
  - **public:** small, hold only the NAT gateway
  - **private:** large, because Auto Mode gives pods VPC IPs; nodes and the NLB live here
  - **isolated:** no route to the internet (no NAT, no IGW) for RDS and Valkey later
- An S3 gateway endpoint attached to the private route tables.
- Outputs: VPC ID and CIDR, and the subnet IDs for each tier.

### Module `eks`

Wraps `eks` 21.30.2.

- **Auto Mode** on, with the built-in `general-purpose` and `system` node pools (see Non-goals).
- **Kubernetes version:** a variable defaulting to the newest version EKS offers in standard support on the day of the build. **Upgrade policy** `STANDARD`.
- **Endpoint:** public and private. `endpoint_public_access_cidrs` is a variable defaulting to `["0.0.0.0/0"]` (ADR-0011), with a `trivy` ignore that says why.
- **Logs:** `audit` and `authenticator` only, kept 14 days.
- **Access:** `authentication_mode = "API"`. `enable_cluster_creator_admin_permissions = false`, so the admin entry doesn't change when CI starts applying. `admin_principal_arns` (a list) each get `AmazonEKSClusterAdminPolicy`, cluster-wide.
- **Secrets encryption** stays at EKS's default (AWS-managed), with no customer-managed KMS key (ADR-0004). If the module creates a key by default, turn that off.
- Outputs: cluster name, endpoint, CA data, the cluster security group ID, the node IAM role name.

### Module `ecr`

Wraps `ecr` 3.2.1. Called once per service from the env, with `for_each` over `["frontend", "backend"]`.

- Name `<project>-<env>-<service>`. That fits `ci-ecr-push`'s `<project>-*` scope from slice 1.
- Immutable tags, scan on push (basic scanning).
- Lifecycle: untagged images expire after 7 days; keep the last 30 images.
- `force_delete` is a variable. dev sets it to `true` so destroy works with images inside.
- Outputs: repository URL and ARN.

### Module `nlb`

Wraps `alb` 10.5.1 with `load_balancer_type = "network"`.

- Internal, in the private subnets. Deletion protection off (a variable; dev keeps it off).
- One **TCP :80** listener forwarding to one **IP** target group, TCP health check.
- A security group on the NLB that lets TCP :80 in from the VPC CIDR only.
- Cross-zone load balancing on, so a target in any AZ serves traffic.
- Outputs: NLB ARN and DNS name, target group ARN, NLB security group ID.
- How pods get registered (the `TargetGroupBinding`), and which security group rule lets the NLB reach them, is slice 3's hand spike and slice 4's work.

### `terraform/envs/dev/infra/`

- **Provider:** `allowed_account_ids = [var.aws_account_id]`, `default_tags` for project, env (`dev`), managed-by and repo, as in bootstrap.
- **Backend:** S3, key `envs/dev/infra/terraform.tfstate`, `use_lockfile = true`. Bucket and region come from `terraform/bootstrap/backend.hcl`, so the bucket name has one source.
- **Variables:** `project`, `region`, `github_owner`/`github_repo` (for the repo tag) in the committed `terraform.tfvars`. `aws_account_id`, `admin_principal_arns` and `alert_email` go in the gitignored `account.auto.tfvars`, the same pattern as bootstrap. Validation on the account ID and the email format.
- **SNS:** topic `<project>-dev-alerts` and an email subscription to `alert_email`. Unencrypted, with a `trivy` ignore citing the CloudWatch/Budgets limit above.
- **Outputs:** everything slice 3's `cluster-vars` and slice 4 will read: VPC and subnet IDs, cluster name and endpoint, target group ARN, NLB DNS name, SNS topic ARN, ECR repository URLs.

### Emulator tests

- One `tests/*.tftest.hcl` per module that applies it and asserts the settings that carry our defaults. Examples: ECR tag immutability and the lifecycle policy JSON; isolated subnets with no `0.0.0.0/0` route; EKS upgrade policy and log types; NLB internal with one TCP:80 listener.
- `envs/dev/infra/tests/` applies the whole env against the emulator, with dummy `account.auto.tfvars` values supplied as test `variables`.
- Each provider block carries `allowed_account_ids = ["000000000000"]`, as `scripts/emulator-test.sh` requires.
- When the emulator can't do something (most likely in EKS or ELBv2), that resource or assert gets a documented skip linking the upstream issue, as slice 0 did. **If a gap hits EKS or the NLB, report it to the user** before working around it.
- Rejection tests (`expect_failures`) for the variable validations.

### Make targets

`make plan` and `make apply` run `init -backend-config=../../../bootstrap/backend.hcl` followed by `plan`/`apply` in `terraform/envs/dev/infra`. Slice 3 extends them to `platform`. Like `make bootstrap`, they expect `AWS_PROFILE` to point at an admin profile.

### Real apply (after the PR's checks pass)

1. User fills in `terraform/envs/dev/infra/account.auto.tfvars`.
2. `make plan`; the user reviews and approves; `make apply`.
3. Confirm the SNS subscription email (manual step 3 in design.md).
4. `aws eks update-kubeconfig`, then `kubectl auth can-i '*' '*'` returns yes.
5. `kubectl get nodes` is empty. `kubectl run` a small test pod (a public ECR image, restricted-friendly), and see it reach `Running` on a node Auto Mode started. Delete the pod.
6. A second `make plan` shows no changes.
7. **Real destroy** (user's choice, 2026-12-04): `terraform destroy` of `infra` finishes on its own. Then check that nothing tagged `project=<project>, env=dev` is left: EC2 instances and ENIs from Auto Mode, load balancers, target groups, the VPC, the `/aws/eks/<cluster>/cluster` log group, and ECR repos. A cleanup problem it turns up (for example, Auto Mode instances outliving the cluster, or EKS writing the log group again) is fixed in this slice.
8. **Re-apply** with `make apply`, repeat steps 4–5, and leave the cluster up for slice 3.

The results go into the PR description, without the account ID.

### Docs

- `docs/design.md` "Verify first": add "Auto Mode starts a node for a pending pod on the built-in pools — slice 2".
- Short note in `README.md` on `make plan` / `make apply` and `account.auto.tfvars`. The full README is slice 8.

## Done when

1. `make lint` and `make test` pass locally and in CI, with no `emulator-smoke` left.
2. The PR lists ADR-0002, 0004, 0006 and 0011, and any emulator skips with their upstream links.
3. The real apply's steps 1–8 pass, each apply and destroy approved by the user.
4. No account ID, user ARN or email in git (`git grep` check).

## Left to the builder

- Exact subnet sizes within the rules above.
- Module inputs and outputs beyond those listed, kept to what slice 2 and the next slice use.
- The exact Kubernetes version (check `aws eks describe-cluster-versions` on build day).
- The test pod's image.
- Assert wording.

## Calls made without asking

- Slice 2's done check changed from "`kubectl get nodes` works" to "a test pod gets a node", because Auto Mode starts no nodes for an empty cluster.
- The access entry takes any IAM principal ARN, because the user's identity is an IAM user.
- `ci-plan`/`ci-apply` access entries wait for slice 7.
- The SNS topic is unencrypted (`trivy` ignore). Encrypting it would need a customer-managed KMS key, which v1 rules out, or it would break slice 5's alarms and Budget.
- ECR repos are per environment (`<project>-<env>-<service>`), following the naming rule. A future multi-env setup in one account may want shared repos instead.
- `awscli` and `kubectl` join `mise.toml` now, because this slice's real-apply steps first use them.
- The cluster creator gets no automatic admin rights; only `admin_principal_arns` do.
