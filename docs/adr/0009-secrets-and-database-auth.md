# ADR-0009: External Secrets Operator; IAM authentication for the database

## Status
Accepted

## Date
2026-11-26

## Context
- Pods need credentials for Postgres and Valkey, and Git must never hold a secret.
- RDS can manage its master password in Secrets Manager and rotate it (every 7 days by default). An app that logs in with that password fails on new connections after each rotation unless it reloads the secret.
- An app that uses the master user also runs with superuser-level rights.

## Decision
- **External Secrets Operator** copies secrets from **AWS Secrets Manager** into Kubernetes Secrets.
- **RDS manages its own master password.**
- **Database login:**
  - A Kubernetes Job run by Flux in the `app` namespace uses the master credentials once to create a least-privilege `app` role with the `rds_iam` grant. Its SQL is idempotent.
  - The backend logs in as `app` with **IAM database authentication**. It generates a short-lived token for each new connection (`aws-sdk-go-v2/feature/rds/auth`), using Pod Identity credentials.
  - The backend's IAM role may only call `rds-db:connect` for that one user.
  - Connections use TLS, verified against the RDS CA bundle.
- **Valkey** uses TLS in transit and an AUTH token kept in Secrets Manager.
- Terraform always creates every Secrets Manager entry External Secrets Operator expects, left empty when a feature is off ([ADR-0012](0012-switches-and-size-tiers-in-terraform.md)).

## Alternatives Considered

### SOPS-encrypted secrets in Git, decrypted by Flux with KMS
- Pros: no extra operator.
- Cons: secrets live in Git, even if encrypted, and someone has to manage the keys.
- Rejected.

### Backend uses the RDS master credentials through External Secrets Operator
- Pros: no Job and no IAM auth code.
- Cons: the app has superuser rights, and every password rotation breaks new connections until the pod reloads the secret.
- Rejected.

## Consequences
- The backend stores no database password, and password rotation can't break it.
- AWS advises IAM database authentication for workloads opening fewer than about 200 new connections per second. Connection pooling keeps the template's tiers well below that.
- Each Secrets Manager entry costs about $0.40 a month, including the empty ones.

Update 2026-12-22: the Job runs in the `backend` namespace, not `app`.

Update 2026-12-28: the Job runs the backend image's `setup-db` mode, and also creates schema `app` owned by `app`, where the backend applies its own migrations ([ADR-0020](0020-backend-runs-its-own-migrations.md)).
