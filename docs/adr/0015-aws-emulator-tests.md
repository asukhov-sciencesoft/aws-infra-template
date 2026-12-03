# ADR-0015: Test Terraform against the AWS Emulator

## Status
Accepted

## Date
2026-11-26

## Context
`terraform validate` and `plan` miss wiring errors that only show up on `apply`, and real applies cost money and need credentials.

In September 2026 AWS published [AWS Emulator](https://github.com/aws/aws-emulator), a local emulator of the AWS APIs. As checked on 2026-11-26:

- **How it runs:** it serves every service at `https://127.0.0.1:9297` with a self-signed certificate. Clients are pointed at it with `AWS_ENDPOINT_URL` and `AWS_CA_BUNDLE`.
- **Fidelity:** it matches AWS most closely on control-plane APIs (create, describe, delete), which are what Terraform calls. Pass rates of AWS's own tests at v1.0.627 for our services:

  | EC2 | RDS | ECR | EKS | ElastiCache | IAM | ELBv2 | S3 | Secrets Manager | SNS, CloudWatch, KMS |
  |---|---|---|---|---|---|---|---|---|---|
  | 70% | 74% | 78% | 82% | 82% | 84% | 85% | 88% | 90% | 92% |

- **Limits:**
  - it doesn't evaluate IAM policies
  - one region and one account per process
  - meant for short test runs
- **EKS:** the emulated cluster serves only a partial Kubernetes API. Pods are records and nothing actually runs, and `kubectl apply` failed as of 2026-11-24.
- **Releases and packaging:**
  - several releases a day; exact versions can be pinned
  - shipped only as `.deb`/`.rpm` packages, plus a Dockerfile to build an image yourself
- **Telemetry** is on by default.

## Decision
- **What runs against it:**
  - each module in `terraform/modules/` has `tests/*.tftest.hcl` files that apply the module to the emulator with `terraform test` and check its key outputs
  - every pull request runs a full `apply` and `destroy` of `bootstrap/` and `envs/dev/infra` against the emulator
- **What doesn't:** the `platform` state, the Kubernetes side and the app tests.
- **Failures block merges.**
- **Version:** pinned to an exact version and raised only in its own PR.
- **Known gaps:** when an emulator gap breaks a test, that test gets a documented skip linking the upstream issue.
- **Runner:** one `scripts/emulator-test.sh` (`make test`) for laptops and CI. It builds the emulator image from AWS's Dockerfile using the pinned package URL, runs it in Docker, sets the environment variables, runs the tests and stops it.
- **Telemetry:** `EMULATOR_TELEMETRY=off` everywhere.

## Alternatives Considered

### Install the `.deb` package directly
- Rejected: it can't be installed on NixOS, which our own workstations run. Docker works the same on every platform.

### Follow the latest emulator version
- Rejected: with several releases a day, results would change with no change to our code.

### Advisory, non-blocking check
- Rejected: checks that never block get ignored.

## Consequences
- **What it proves:** wiring and parameter combinations. It doesn't prove IAM permissions (policies aren't evaluated) or runtime behaviour. Those are still checked by `trivy config` and the real dev apply.
- **Kubernetes manifests** are covered only by `kustomize build` and `kubeconform`.
- **Rollout:** the weekly Renovate run opens a separate PR for each new emulator version ([ADR-0018](0018-mise-and-renovate.md)).
- **To verify first:** that the Terraform AWS provider honours `AWS_ENDPOINT_URL` for every service we use. S3 requests must use path-style addressing.
- **Known gaps (found at 1.0.888, still open at 1.0.1031):** `aws_s3_bucket` can't be tested. AWS provider 6.x reads bucket tags through S3 Control, and the SDK always puts the account ID in the S3 Control host name (`000000000000.127.0.0.1`), so the request never reaches the emulator ([emulator docs](https://docs.aws.amazon.com/emulator/latest/userguide/point-sdk-to-emulator.html#point-sdk-host-names), upstream [aws/aws-emulator#56](https://github.com/aws/aws-emulator/issues/56)). The smoke test keeps it commented out. Every other service the template uses applied cleanly, with region-scoped ARNs.
