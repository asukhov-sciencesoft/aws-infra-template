# ADR-0014: CI checks and three least-privilege CI roles

## Status
Accepted

## Date
2026-11-26

## Context
- Merging to `master` applies Terraform, so pull requests must catch breakage before the merge.
- CI must not hold long-lived AWS keys.
- Code in a pull request must not be able to assume an admin role.

## Decision
CI authenticates to AWS through **GitHub OIDC**, using three roles created in `bootstrap/`:

| Role | Who can assume it | Permissions |
|---|---|---|
| `ci-plan` | any pull request in this repository | AWS `ReadOnlyAccess`, Terraform state access, reading the Flux deploy-key secret, and a read-only EKS access entry |
| `ci-apply` | only `master`, running in the `dev` GitHub environment | `AdministratorAccess` |
| `ci-ecr-push` | only the app workflow on `master` | pushing to this project's ECR repositories |

**Pull request checks:**
- betterleaks ([ADR-0017](0017-betterleaks-secret-scanning.md))
- Terraform `fmt -check`, `validate`, `tflint`, `trivy config`
- the AWS Emulator tests ([ADR-0015](0015-aws-emulator-tests.md))
- `terraform plan` with `ci-plan`, posted as a PR comment
- `kustomize build` for each overlay, then `kubeconform`, including the add-ons' custom resources
- `go vet` and `go test`
- images built without pushing, then scanned:
  - `trivy image` fails on CRITICAL vulnerabilities that have a fix
  - betterleaks scans the image

**On `master`:**
- `terraform apply` with `ci-apply`
- images pushed to ECR with `ci-ecr-push`, and the tag committed through the GitHub App ([ADR-0008](0008-protected-master-and-image-tag-commits.md))
- betterleaks scans the pushed commits

**Local:** a `Makefile` (`bootstrap`, `plan`, `apply`, `test`, `destroy`) calls the scripts in `scripts/`. Every target runs inside the Flox environment ([ADR-0016](0016-flox-and-renovate.md)).

## Alternatives Considered

### One CI role for everything
- Rejected: code in any pull request could assume admin rights.

### A tightly scoped policy for the apply role instead of `AdministratorAccess`
- Pros: least privilege on paper.
- Cons: Terraform creates IAM roles anyway, and keeping a scoped admin policy current is never-ending work.
- Rejected: what actually guards `ci-apply` is that only merged code can assume it.

## Consequences
- **No Infracost and no pre-commit framework.** The one exception is the betterleaks hook ([ADR-0017](0017-betterleaks-secret-scanning.md)).
- **Platform plans:** `ci-plan` needs the deploy-key secret and read access to the cluster to plan the `platform` state.
- **PRs without AWS credentials** still get the emulator results.
