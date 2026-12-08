# Slice 2: `infra` core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `terraform/envs/dev/infra` (VPC, EKS Auto Mode, internal NLB + target group, SNS topic, ECR repos) from four thin wrapper modules with emulator tests, then prove it on the sandbox account: apply, a pod gets a node, real destroy leaves nothing, re-apply.

**Architecture:**
- **Four wrappers** in `terraform/modules/{ecr,vpc,nlb,eks}`, each over a pinned terraform-aws-modules module and exposing only the inputs listed here.
- **Tests read back from the API:** each module's `tests/main.tftest.hcl` applies the module, then a second `run` uses a small helper module, `tests/readback/`, whose data sources read what was created. The asserts check those values, not our own inputs echoed back.
- **`envs/dev/infra`** wires the modules together, plus the SNS topic as plain resources. Its test applies and destroys the whole env against the emulator.
- **Real AWS last:** local `make plan` / `make apply`, each approved by the user.

**Tech Stack:** Terraform 1.17.2, hashicorp/aws `~> 6.74`, terraform-aws-modules vpc 6.9.0, eks 21.30.2, ecr 3.2.1, alb 10.5.1, AWS Emulator 1.0.1031, mise (adds awscli, kubectl).

**Spec:** [`docs/superpowers/specs/2026-12-04-slice-2-infra-core-design.md`](../specs/2026-12-04-slice-2-infra-core-design.md)

## Global Constraints

**Git and GitHub**
- Branch `slice-2-infra-core` from `master`. `master` is protected: the work lands through a PR with green `secrets`, `lint` and `emulator-test` checks. Merging needs the user's go-ahead.
- **Never committed:** the AWS account ID, the user's IAM ARN, the alert email, any `account.auto.tfvars`, `*.tfstate`, `*_override.tf`.

**Tools:** run everything through `mise exec --`. Real-AWS steps also need `AWS_PROFILE=AI_default_env_for_devops` (region `eu-central-1`). If the provider can't read the `aws login` credentials, first run `eval "$(aws configure export-credentials --format env)"`.

**Terraform**
- `required_version = ">= 1.10"`, `hashicorp/aws` `~> 6.74` in every `versions.tf`, including `tests/readback/`.
- Module pins exactly: `terraform-aws-modules/vpc/aws` `6.9.0`, `eks/aws` `21.30.2`, `ecr/aws` `3.2.1`, `alb/aws` `10.5.1`.
- Modules have no `provider` blocks and no `tags` inputs; tags come from the root's `default_tags` (project, env, managed-by, repo).
- Layout: `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`. Every variable and output has a `description`.
- Names: `<project>-<env>-…`. With the committed tfvars, the cluster is `aws-infra-template-dev`.

**Every `*.tftest.hcl`** starts with exactly this provider block (`scripts/emulator-test.sh` refuses files without the guard):

```hcl
provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}
```

**Emulator gaps:** when the emulator can't do something, comment out only that resource or assert, with a one-line comment linking the upstream `aws/aws-emulator` issue (or saying none exists yet). List each gap in the PR description. **A gap in EKS or ELBv2 goes to the user before you work around it**, because it may change ADR-0015.

**trivy:** never raise the threshold or skip a directory. Findings the spec accepts on purpose get an inline `#trivy:ignore:<ID>` comment right above the resource or module call, with a one-line reason:
- public EKS endpoint and its open CIDR list: ADR-0011
- EKS secrets without a customer-managed KMS key, and ECR without one: ADR-0004
- unencrypted SNS topic: CloudWatch alarms and Budgets can't publish to a topic encrypted with `aws/sns`

Use the IDs trivy actually prints.

**Test values:** project `tpl`, env `dev`, account `000000000000`, admin ARN `arn:aws:iam::000000000000:user/admin`, alert email `alerts@example.com`.

## Review Focus

1. **Isolated subnets that quietly get a NAT or internet route.** RDS and Valkey will sit there. Test: Task 2 reads back every route of the isolated route tables and asserts that none has a gateway or NAT target.
2. **An admin ARN with a typo or the wrong account.** Real EKS refuses it only at apply time, after the cluster exists. Test: Task 4 has an `expect_failures` run for a non-ARN value; Task 5's account check rejects a non-12-digit ID.
3. **A real destroy blocked by leftovers** (ECR images, Auto Mode instances or ENIs, the EKS log group written again). The emulator can't show these. Test: Task 7, Steps 6–7, plus `force_delete` asserted in Task 1.
4. **The cluster creator getting hidden admin rights,** which would change the access entries when CI starts applying. Test: Task 4 asserts the cluster has exactly one access entry: the given admin.
5. **Secrets in the public repo** (account ID, user ARN, email). Test: Task 5, Step 6 checks `git check-ignore` and `git grep`.

---

**Before Task 1:** `git switch -c slice-2-infra-core`, then commit the spec and this plan (`docs: slice 2 spec and plan`).

### Task 1: Module `ecr`

**Files:**
- Create: `terraform/modules/ecr/{main,variables,outputs,versions}.tf`
- Create: `terraform/modules/ecr/tests/main.tftest.hcl`, `terraform/modules/ecr/tests/readback/{main,versions}.tf`

**Interfaces:**
- Produces: inputs `name` (string), `force_delete` (bool, default `false`). Outputs `repository_url`, `repository_arn`, `repository_name`.

- [ ] **Step 1: Write the readback helper and the failing test**

`tests/readback/main.tf`: variable `name`. It reads `data "aws_ecr_repository"` and `data "aws_ecr_lifecycle_policy"`, and outputs `image_tag_mutability`, `scan_on_push` and `lifecycle_policy` (the JSON string). If `aws_ecr_lifecycle_policy` doesn't exist as a data source in the pinned provider, read the policy with `data "aws_ecr_repository"` alone and assert the lifecycle policy through a wrapper output `lifecycle_policy` instead.

`tests/main.tftest.hcl`: `variables { name = "tpl-dev-backend" }`.
- `run "apply"` (`command = apply`). Asserts:
  - `output.repository_name == "tpl-dev-backend"`
  - `strcontains(output.repository_arn, ":eu-central-1:")`
- `run "readback"`, using `module { source = "./tests/readback" }` and `variables { name = run.apply.repository_name }`. Asserts:
  - `output.image_tag_mutability == "IMMUTABLE"`
  - `output.scan_on_push`
  - the decoded `lifecycle_policy` has two rules: one with `tagStatus = "untagged"`, `countType = "sinceImagePushed"`, `countNumber = 7`, `countUnit = "days"`; one with `tagStatus = "any"`, `countType = "imageCountMoreThan"`, `countNumber = 30`
- `run "force_delete_passed"` (`command = plan`, `variables { force_delete = true }`). Asserts that the wrapper's `force_delete` output is `true`. Add a `force_delete` output for this.

- [ ] **Step 2: Run it and see it fail**

Run: `mise exec -- make test`
Expected: `FAIL terraform/modules/ecr` (no module code yet). Other dirs pass.

- [ ] **Step 3: Implement the wrapper**

Call `ecr` 3.2.1 with:
- `repository_name = var.name`
- `repository_image_tag_mutability = "IMMUTABLE"`
- `repository_image_scan_on_push = true`
- `repository_force_delete = var.force_delete`
- `repository_lifecycle_policy` with the two rules above, untagged rule first (priority 1)
- `create_repository_policy = false`

- [ ] **Step 4: Run the tests and see them pass**

Run: `mise exec -- make test`, then `mise exec -- make lint`
Expected: `PASS terraform/modules/ecr`, and lint is clean (add the KMS trivy ignore if it fires).

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/ecr
git commit -m "feat(modules): ecr wrapper with immutable tags, scan on push and lifecycle rules"
```

### Task 2: Module `vpc`

**Files:**
- Create: `terraform/modules/vpc/{main,variables,outputs,versions}.tf`
- Create: `terraform/modules/vpc/tests/main.tftest.hcl`, `terraform/modules/vpc/tests/readback/{main,versions}.tf`

**Interfaces:**
- Produces: inputs `name` (string), `cidr` (string, default `"10.20.0.0/16"`), `single_nat_gateway` (bool, default `true`). Outputs `vpc_id`, `vpc_cidr`, `public_subnet_ids`, `private_subnet_ids`, `isolated_subnet_ids`, `isolated_route_table_ids`, `private_route_table_ids` (all lists of strings except the first two).

- [ ] **Step 1: Write the readback helper and the failing test**

`tests/readback/main.tf`: variables `isolated_route_table_ids` and `vpc_id`. A `data "aws_route_table"` per isolated route table; output `isolated_routes`, a flat list of each route's target IDs (`gateway_id`, `nat_gateway_id`, `transit_gateway_id`, `vpc_peering_connection_id`, `network_interface_id`), keeping only non-empty values. Also `data "aws_vpc_endpoint"` for service `com.amazonaws.eu-central-1.s3` in `vpc_id`; output `s3_endpoint_type` and `s3_endpoint_route_tables`.

`tests/main.tftest.hcl`: `variables { name = "tpl-dev" }`.
- `run "apply"` asserts:
  - three each of public, private and isolated subnets
  - `output.vpc_cidr == "10.20.0.0/16"`
- `run "readback"` asserts:
  - `length(output.isolated_routes) == 0`
  - `output.s3_endpoint_type == "Gateway"`
  - `toset(output.s3_endpoint_route_tables) == toset(run.apply.private_route_table_ids)`
- `run "rejects_bad_cidr"` (`command = plan`, `variables { cidr = "not-a-cidr" }`, `expect_failures = [var.cidr]`)

- [ ] **Step 2: Run it and see it fail**

Run: `mise exec -- make test`
Expected: `FAIL terraform/modules/vpc`.

- [ ] **Step 3: Implement the wrapper**

Call `vpc` 6.9.0 with:
- `azs`: the first three of `data "aws_availability_zones" "available" { state = "available" }`
- subnets from `cidrsubnet`, suggested layout:
  - private: three `/19` (`netnum` 0–2)
  - public: three `/24` (`netnum` 96–98)
  - isolated: three `/24` (`netnum` 100–102)
- isolated subnets go in `intra_subnets`, which get no routes, not `database_subnets`
- `enable_nat_gateway = true`, `single_nat_gateway = var.single_nat_gateway`, `one_nat_gateway_per_az = !var.single_nat_gateway`
- `map_public_ip_on_launch = false`, `enable_dns_hostnames = true`
- `aws_vpc_endpoint` (Gateway, S3) attached to `module.this.private_route_table_ids`. It's a plain resource: the vpc module's endpoint submodule would be one more pin for one resource.
- validation on `cidr`: `can(cidrhost(var.cidr, 0))`

- [ ] **Step 4: Run the tests and see them pass**

Run: `mise exec -- make test`, then `mise exec -- make lint`
Expected: `PASS terraform/modules/vpc`; lint clean.

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/vpc
git commit -m "feat(modules): vpc wrapper with public, private and isolated subnets and S3 endpoint"
```

### Task 3: Module `nlb`

**Files:**
- Create: `terraform/modules/nlb/{main,variables,outputs,versions}.tf`
- Create: `terraform/modules/nlb/tests/main.tftest.hcl`, `terraform/modules/nlb/tests/readback/{main,versions}.tf`

**Interfaces:**
- Consumes: Task 2's module, in the test only, to get a VPC and subnets.
- Produces: inputs `name`, `vpc_id`, `vpc_cidr` (strings), `subnet_ids` (list), `deletion_protection` (bool, default `false`). Outputs `arn`, `dns_name`, `target_group_arn`, `security_group_id`.

- [ ] **Step 1: Write the readback helper and the failing test**

`tests/readback/main.tf`: variables `arn`, `target_group_arn`. It uses `data "aws_lb"`, `data "aws_lb_listener"` (by `load_balancer_arn` and `port = 80`) and `data "aws_lb_target_group"`. Outputs:
- `internal`, `load_balancer_type`, `deletion_protection`, `cross_zone`
- `listener_protocol`, `listener_target_group_arn`
- `tg_protocol`, `tg_target_type`, `tg_health_check_protocol`

`tests/main.tftest.hcl`:
- `run "network"`: `module { source = "../vpc" }` with `variables { name = "tpl-dev" }`
- `run "apply"`: `variables { name = "tpl-dev", vpc_id = run.network.vpc_id, vpc_cidr = run.network.vpc_cidr, subnet_ids = run.network.private_subnet_ids }`
- `run "readback"` asserts:
  - `output.internal`
  - `output.load_balancer_type == "network"`
  - `!output.deletion_protection`
  - `output.cross_zone`
  - `output.listener_protocol == "TCP"`
  - `output.listener_target_group_arn == run.apply.target_group_arn`
  - `output.tg_protocol == "TCP"`
  - `output.tg_target_type == "ip"`
  - `output.tg_health_check_protocol == "TCP"`

  Read `cross_zone` from the `aws_lb` attributes, or from `enable_cross_zone_load_balancing` if the data source exposes it.

- [ ] **Step 2: Run it and see it fail**

Run: `mise exec -- make test`
Expected: `FAIL terraform/modules/nlb`.

- [ ] **Step 3: Implement the wrapper**

Call `alb` 10.5.1 with:
- `load_balancer_type = "network"`, `internal = true`, `subnets = var.subnet_ids`, `vpc_id`
- `enable_deletion_protection = var.deletion_protection`
- `enable_cross_zone_load_balancing = true`
- the module's security group, with one ingress rule (TCP 80 from `var.vpc_cidr`) and egress to `var.vpc_cidr`
- `listeners = { http = { port = 80, protocol = "TCP", forward = { target_group_key = "frontend" } } }`
- `target_groups = { frontend = { protocol = "TCP", port = 80, target_type = "ip", create_attachment = false, health_check = { protocol = "TCP" } } }`

`create_attachment = false` because slice 4's `TargetGroupBinding` registers the pods.

- [ ] **Step 4: Run the tests and see them pass**

Run: `mise exec -- make test`, then `mise exec -- make lint`
Expected: `PASS terraform/modules/nlb`; lint clean. An ELBv2 emulator gap goes to the user (Global Constraints).

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/nlb
git commit -m "feat(modules): internal nlb wrapper with TCP:80 listener and IP target group"
```

### Task 4: Module `eks`

**Files:**
- Create: `terraform/modules/eks/{main,variables,outputs,versions}.tf`
- Create: `terraform/modules/eks/tests/main.tftest.hcl`, `terraform/modules/eks/tests/readback/{main,versions}.tf`

**Interfaces:**
- Consumes: Task 2's module, in the test only.
- Produces: inputs:
  - `name`, `vpc_id` (strings)
  - `subnet_ids` (list)
  - `kubernetes_version` (string, default `"1.37"`, the newest in standard support on 2026-12-04)
  - `endpoint_public_access_cidrs` (list, default `["0.0.0.0/0"]`)
  - `admin_principal_arns` (list of strings, no default)

  Outputs `cluster_name`, `cluster_endpoint`, `cluster_certificate_authority_data`, `cluster_security_group_id` (extra control-plane SG), `cluster_primary_security_group_id` (the SG nodes and pods use), `node_iam_role_name`.

- [ ] **Step 1: Write the readback helper and the failing test**

`tests/readback/main.tf`: variable `cluster_name`. It uses `data "aws_eks_cluster"`, `data "aws_eks_access_entries"` (or list them with `aws_eks_access_entry` if there's no plural data source) and `data "aws_cloudwatch_log_group"` for `/aws/eks/<cluster_name>/cluster`. Outputs:
- `support_type`, `log_types`
- `auto_mode`, `node_pools`
- `endpoint_public`, `endpoint_private`
- `auth_mode`, `access_principals`
- `log_retention`

`tests/main.tftest.hcl`:
- `run "network"`: `module { source = "../vpc" }`
- `run "apply"`: `variables { name = "tpl-dev", vpc_id = run.network.vpc_id, subnet_ids = run.network.private_subnet_ids, admin_principal_arns = ["arn:aws:iam::000000000000:user/admin"] }`
- `run "readback"` asserts:
  - `output.support_type == "STANDARD"`
  - `toset(output.log_types) == toset(["audit", "authenticator"])`
  - `output.auto_mode`
  - `toset(output.node_pools) == toset(["general-purpose", "system"])`
  - `output.endpoint_public && output.endpoint_private`
  - `output.auth_mode == "API"`
  - `output.access_principals == ["arn:aws:iam::000000000000:user/admin"]` (exactly one: no creator entry)
  - `output.log_retention == 14`
- `run "rejects_bad_admin_arn"` (`command = plan`, `admin_principal_arns = ["admin"]`, `expect_failures = [var.admin_principal_arns]`)

- [ ] **Step 2: Run it and see it fail**

Run: `mise exec -- make test`
Expected: `FAIL terraform/modules/eks`.

- [ ] **Step 3: Implement the wrapper**

Call `eks` 21.30.2 with:
- `name`, `kubernetes_version`, `vpc_id`, `subnet_ids`
- `compute_config = { enabled = true, node_pools = ["general-purpose", "system"] }`
- `upgrade_policy = { support_type = "STANDARD" }`
- `endpoint_public_access = true`, `endpoint_private_access = true`, `endpoint_public_access_cidrs`
- `enabled_log_types = ["audit", "authenticator"]`, `cloudwatch_log_group_retention_in_days = 14`
- `authentication_mode = "API"`, `enable_cluster_creator_admin_permissions = false`
- `access_entries`: one per ARN in `admin_principal_arns`, each with policy `arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy`, `access_scope = { type = "cluster" }`
- `create_kms_key = false`, `encryption_config = null` (ADR-0004: AWS-managed keys)
- `enable_irsa = false` (Pod Identity only, ADR-0006)
- `deletion_protection = false`

Validation on `admin_principal_arns`: every entry matches `^arn:aws:iam::[0-9]{12}:(user|role)/.+$`, and the list isn't empty.

- [ ] **Step 4: Run the tests and see them pass**

Run: `mise exec -- make test`, then `mise exec -- make lint`
Expected: `PASS terraform/modules/eks`; lint clean, with the ADR-0011/0004 trivy ignores. An EKS emulator gap goes to the user.

- [ ] **Step 5: Commit**

```bash
git add terraform/modules/eks
git commit -m "feat(modules): eks auto mode wrapper with standard support, audit logs and admin access entries"
```

### Task 5: `envs/dev/infra`, Make targets, tooling and cleanup

**Files:**
- Create: `terraform/envs/dev/infra/{main,variables,outputs,versions}.tf`, `terraform.tfvars`, `tests/infra.tftest.hcl`
- Delete: `terraform/emulator-smoke/`
- Modify:
  - `scripts/lint.sh`: drop `--skip-dirs terraform/emulator-smoke`
  - `.gitignore`: `terraform/bootstrap/account.auto.tfvars` → `account.auto.tfvars`; drop the `emulator-smoke` line
  - `Makefile`: add `plan`, `apply`
  - `mise.toml`, `mise.lock`: add `awscli` and `kubectl`
  - `docs/design.md`: add a "Verify first" row
  - `README.md`: a short note

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces (outputs slice 3 reads):
  - `vpc_id`, `private_subnet_ids`, `isolated_subnet_ids`
  - `cluster_name`, `cluster_endpoint`, `cluster_primary_security_group_id`
  - `target_group_arn`, `nlb_dns_name`, `nlb_security_group_id`
  - `alerts_topic_arn`
  - `ecr_repository_urls` (map: service → URL)

- [ ] **Step 1: Write the failing env test**

`tests/infra.tftest.hcl`: `variables { project = "tpl", aws_account_id = "000000000000", admin_principal_arns = ["arn:aws:iam::000000000000:user/admin"], alert_email = "alerts@example.com", github_owner = "acme", github_repo = "app" }`.
- `run "apply"` (`command = apply`) asserts:
  - `output.cluster_name == "tpl-dev"`
  - `keys(output.ecr_repository_urls) == ["backend", "frontend"]`, and each URL ends in `/tpl-dev-<service>`
  - `aws_sns_topic.alerts.name == "tpl-dev-alerts"`
  - `aws_sns_topic_subscription.email.protocol == "email"`
  - `aws_sns_topic_subscription.email.endpoint == "alerts@example.com"`
  - `output.target_group_arn != ""`
- `run "rejects_bad_account_id"` (plan, `aws_account_id = "123"`, `expect_failures = [var.aws_account_id]`)
- `run "rejects_bad_email"` (plan, `alert_email = "nope"`, `expect_failures = [var.alert_email]`)

- [ ] **Step 2: Run it and see it fail**

Run: `mise exec -- make test`
Expected: `FAIL terraform/envs/dev/infra`.

- [ ] **Step 3: Implement the env**

- `versions.tf`: like bootstrap's, but AWS only, with `backend "s3" { key = "envs/dev/infra/terraform.tfstate", use_lockfile = true, encrypt = true }`.
- `main.tf`:
  - provider as in bootstrap (`allowed_account_ids`, `default_tags` with `env = "dev"`)
  - `locals { name = "${var.project}-dev" }`
  - module calls in this order:
    - `vpc` (`name = local.name`)
    - `eks` (private subnets; `admin_principal_arns`; `endpoint_public_access_cidrs` passed through)
    - `nlb` (private subnets)
    - `ecr` with `for_each = toset(["frontend", "backend"])`, `name = "${local.name}-${each.key}"`, `force_delete = true`
  - `aws_sns_topic.alerts` (`${local.name}-alerts`) and `aws_sns_topic_subscription.email`
- `variables.tf`:
  - `project`
  - `region` (default `eu-central-1`)
  - `aws_account_id` (12-digit validation, as in bootstrap)
  - `github_owner`, `github_repo`
  - `admin_principal_arns`
  - `alert_email` (validation `can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))`)
  - `endpoint_public_access_cidrs` (default `["0.0.0.0/0"]`)
- `terraform.tfvars`: the same three values as `terraform/bootstrap/terraform.tfvars`.

- [ ] **Step 4: Delete the smoke config and wire the rest**

- `git rm -r terraform/emulator-smoke`; edit `scripts/lint.sh` and `.gitignore` as listed above.
- `Makefile`: both targets first run `terraform -chdir=terraform/envs/dev/infra init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl`, then `plan` or `apply`. Add them to `.PHONY`.
- `mise use awscli@<latest> kubectl@<latest>`. Kubectl's minor version must be within one of 1.37. Check that `mise.lock` updated, and that `mise exec -- aws --version` and `mise exec -- kubectl version --client` run on NixOS. If awscli won't run on NixOS, leave it out and tell the user.
- `docs/design.md` "Verify first": add the row `| Auto Mode starts a node for a pending pod on the built-in pools | slice 2 |`.
- `README.md`: 3–5 lines on `make plan` / `make apply`, the env's `account.auto.tfvars` (`aws_account_id`, `admin_principal_arns`, `alert_email`), and `AWS_PROFILE`.

- [ ] **Step 5: Run everything**

Run: `mise exec -- make test && mise exec -- make lint`
Expected: every dir `PASS`, no `emulator-smoke` line, lint clean (with the SNS trivy ignore).

- [ ] **Step 6: Secret check**

Run:
```bash
printf 'aws_account_id = "000000000000"\n' > terraform/envs/dev/infra/account.auto.tfvars
git check-ignore terraform/envs/dev/infra/account.auto.tfvars terraform/bootstrap/account.auto.tfvars
rm terraform/envs/dev/infra/account.auto.tfvars
git grep -nE '[0-9]{12}|@scnsoft\.com' -- . ':!*.lock.hcl' ':!mise.lock'
```
Expected: both paths printed by `check-ignore`. `git grep` prints only the emulator's `000000000000` and the `integration_id`/pinned hashes, with no real account ID or email.

- [ ] **Step 7: Commit**

```bash
git add -A terraform .gitignore Makefile mise.toml mise.lock scripts/lint.sh docs/design.md README.md
git commit -m "feat(envs/dev/infra): vpc, eks auto mode, nlb, ecr and alerts topic; make plan/apply; drop emulator-smoke"
```

### Task 6: Pull request

- [ ] **Step 1:** `git push -u origin slice-2-infra-core`, then `gh pr create`. The body lists:
  - ADR-0002, 0004, 0006, 0011
  - the spec and this plan
  - every emulator skip with its upstream link
  - every trivy ignore
  - a "Real apply" section, left empty for Task 7

  End the body with the attribution line the session gives.
- [ ] **Step 2:** `gh pr checks --watch`
  Expected: `secrets`, `lint`, `emulator-test` all pass. A failure goes back through the owning task.

### Task 7: Real apply, destroy, re-apply (sandbox; every apply and destroy needs the user's approval)

Run from the PR branch.

- [ ] **Step 1: Fill in `terraform/envs/dev/infra/account.auto.tfvars`** with `aws_account_id`, `admin_principal_arns = [<output of aws sts get-caller-identity --query Arn>]` and `alert_email` (ask the user for the address). Confirm that `git status` doesn't list the file.
- [ ] **Step 2: Plan.** Run `mise exec -- make plan`, show the user the resource count and anything surprising, and wait for approval.
- [ ] **Step 3: Apply.** Run `mise exec -- make apply`. Ask the user to click the SNS confirmation email.
- [ ] **Step 4: Access.** Run:

  ```bash
  aws eks update-kubeconfig --name aws-infra-template-dev --region eu-central-1
  kubectl auth can-i '*' '*'
  ```

  Expected: `yes`.
- [ ] **Step 5: A pod gets a node.**
  - `kubectl get nodes` is expected to be empty.
  - `kubectl run probe --image=public.ecr.aws/docker/library/busybox:stable --restart=Never -- sleep 300`, then `kubectl wait --for=condition=Ready pod/probe --timeout=10m` and `kubectl get nodes`. Expected: the pod is Ready, and there's one node.
  - `kubectl delete pod probe`.
  - A second `mise exec -- make plan` shows `No changes.`
- [ ] **Step 6: Real destroy** (user approves). From the repo root run `TF_DATA_DIR=$PWD/.tfdata/dev-infra mise exec -- terraform -chdir=terraform/envs/dev/infra destroy`. Expected: it finishes without manual help.
- [ ] **Step 7: Nothing left.** Run each of these; each must print nothing:

  ```bash
  aws resourcegroupstaggingapi get-resources --tag-filters Key=project,Values=aws-infra-template Key=env,Values=dev --query 'ResourceTagMappingList[].ResourceARN' --output text
  aws ec2 describe-instances --include-managed-resources --filters Name=tag:eks:eks-cluster-name,Values=aws-infra-template-dev Name=instance-state-name,Values=pending,running,stopping,stopped --query 'Reservations[].Instances[].InstanceId' --output text
  aws ec2 describe-vpcs --filters Name=cidr,Values=10.20.0.0/16 --query 'Vpcs[].VpcId' --output text
  aws logs describe-log-groups --log-group-name-prefix /aws/eks/aws-infra-template-dev --query 'logGroups[].logGroupName' --output text
  aws ecr describe-repositories --query 'repositories[?starts_with(repositoryName,`aws-infra-template-dev`)].repositoryName' --output text
  ```

  Tagging API results can lag a few minutes; recheck once before calling it a leftover. If something is left, find out why, fix it in the code (for example, EKS writing the log group again → own the log group differently or add ordering), commit the fix on the branch, and repeat Steps 3–7.
- [ ] **Step 8: Re-apply** (user approves). Run `mise exec -- make apply`, then Steps 4–5 again. Leave the cluster running for slice 3.
- [ ] **Step 9: Record and hand over.** Fill in the PR's "Real apply" section: what passed, the resource count, any leftover found and fixed, durations. Leave out the account ID, ARN and email. Update the memory note on slice progress. Ask the user before merging.
