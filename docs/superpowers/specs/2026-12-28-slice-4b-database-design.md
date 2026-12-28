# Slice 4b: RDS, IAM database login and the items list — design

**Status:** Approved by the user, 2026-12-28; builder check done (nothing open for the user). Part of the v1 build described in [`docs/design.md`](../../design.md). Follows [slice 4](2026-12-22-slice-4-apps-design.md), which left the database out *(user's choice: option A)*. Built by Sonnet subagents, one plan task at a time, reviewed by the controller session; the final whole-branch review runs on Opus *(user's choice, slice 4)*.

## Why

Slice 4 proved NLB → frontend → backend. Slice 4b adds the third piece the template exists for, PostgreSQL, and the login model ADR-0009 promised: the backend never holds a database password. It also gives the sample app real data to show, which design.md's success criterion 2 needs ("the frontend reads and writes items in Postgres via the backend").

Implements ADR-0009 (the database half), design.md's RDS section and the RDS column of the size tiers (ADR-0012). Closes three items design.md parked for 4b: backend egress to the Pod Identity agent, ClusterSecretStore `conditions`, and scoping ESO's trust policy with Pod Identity session tags.

## Goals

1. **RDS PostgreSQL** in `infra`, through a new `terraform/modules/rds`: newest major version, minor upgrades applied automatically, single-AZ, 7 days of backups, no deletion protection, **no final snapshot** *(user's choice)*, master password managed by RDS, IAM database authentication on, in the isolated subnets, reachable only from the cluster on 5432. Instance class from the tier table.
2. **`platform`:** a Pod Identity role for the backend that can only `rds-db:connect` as `app`; ESO's policy gains the one master-secret ARN; both roles' trust policies are scoped with session tags; new `cluster-vars` keys.
3. **Backend:** logs in as `app` with IAM tokens over verified TLS; **applies its own schema migrations at start-up** *(user's choice A)*; serves the items API; `/api/status` checks Postgres for real; a `setup-db` mode for the Job.
4. **GitOps:** the master-password ExternalSecret, the database-setup Job (in the backend app, running the backend image, *user's choice A*), the backend's ServiceAccount and network policies; the ClusterSecretStore limited to the `backend` namespace.
5. **Frontend:** the items list and an "add item" form next to the status panel.
6. **Tests:** Go tests against a real Postgres in CI; the `infra` emulator test covers RDS.
7. **Real apply on the sandbox** (which rebuilds it after the holiday destroy) and the checks in [Done when](#done-when).

## Non-goals

- **The CloudWatch alarm on RDS health, `/metrics`, dashboards.** Slice 5.
- **Valkey and the app S3 bucket.** Slice 6.
- **CI image builds.** Slice 7; `make images` still runs from the user's machine.
- **Prod settings** (Multi-AZ, deletion protection, final snapshot): module variables only, untested until a prod environment exists (ADR-0002).
- **Keeping dev data across a destroy** *(user's choice)*. Each rebuild starts with an empty database plus the migrations.
- **Performance Insights, Enhanced Monitoring, log exports to CloudWatch, RDS Proxy.**
- **Editing or deleting items, paging, API auth.**
- **A migration library and down migrations.** A project that outgrows the runner can switch to a library later.

## Anti-goals

Slice 4b is a failure, even if every check is green, when:

- **The backend holds a database password,** or its Deployment references the master Secret in any way.
- **The backend's role can connect as any user other than `app`,** or do anything else in AWS.
- **A database connection skips TLS verification** (anything weaker than full verification of the certificate and host name).
- **RDS is reachable** from anything but the cluster primary security group, is publicly accessible, or sits in a subnet with an internet route.
- **`app` can create objects outside its own schema,** create roles, or holds `rds_superuser`.
- **A failing migration takes the running app down.** Old pods must keep serving while new ones fail.
- **Two replicas starting together both apply the same migration.**
- **The Job's SQL fails on a second run.**
- **ESO can read any secret** other than `<project>-dev/*` and the one RDS master secret, or the ClusterSecretStore serves a namespace other than `backend`.
- **User text reaches the page as HTML** (the frontend inserts item names as text).
- **An account ID, ARN, endpoint or secret lands in git.**
- **Anything is left over from the hand checks,** or `make plan` shows drift.

## Constraints and facts

- **Sandbox state:** `platform` and `infra` were destroyed on 2026-12-25; `bootstrap` was kept; ECR is empty. The live run starts with `make apply`. RDS adds about 5–10 minutes to the `infra` apply and to its destroy. A fresh `infra` apply re-creates the SNS subscription, so the user must confirm the email again.
- **The RDS-managed master secret** is named `rds!db-<uuid>`, outside ESO's `<project>-dev/` prefix. Its JSON holds `username` and `password`. RDS rotates it every 7 days and encrypts it with the `aws/secretsmanager` key by default; reading it through Secrets Manager is expected to need no extra KMS grant (the builder confirms). Terraform exposes its ARN as `master_user_secret[0].secret_arn`.
- **IAM database login:**
  - The resource is `arn:aws:rds-db:<region>:<account>:dbuser:<DbiResourceId>/app`.
  - A token lasts 15 minutes and is only checked when a connection opens. The backend builds it by signing locally, with no AWS API call, using credentials from the Pod Identity agent at `169.254.170.23`, port 80.
  - Granting `rds_iam` to a role turns off its password login.
- **RDS's master user is not a real superuser** (`rds_superuser`). Since Postgres 16, a role created by a `CREATEROLE` user gives its creator ADMIN on it but not SET, so `CREATE SCHEMA … AUTHORIZATION app` fails unless the master first grants `app` to itself. A test run as the stock `postgres` superuser would hide this, so the setup tests run as a non-superuser with `CREATEROLE`. Vanilla Postgres has no `rds_iam` role, so the tests create a stand-in.
- **TLS:** `rds.force_ssl` is on by default from Postgres 15. The RDS certificate authorities aren't in public trust stores, so the backend carries AWS's CA bundle.
- **Version pinning:** setting `engine_version` to the major only (for example `"18"`) lets automatic minor upgrades happen without plan drift. A full version would drift after the first upgrade.
- **Emulator:** its RDS fidelity was 74% on v1.0.627. Whether it can create an instance with a managed master password is unknown. Gaps use `override_resource` or a documented skip (ADR-0015).
- **Pod Identity** credentials reach only pods created after the association exists, and only through a named ServiceAccount (the backend runs as `default` today). The backend keeps `automountServiceAccountToken: false`; Pod Identity mounts its own token, which the live run confirms.
- **Network policy:** the `backend` namespace denies all traffic by default, and DNS is allowed by port (slice 4). RDS's IP can change. The three isolated subnets (`cidrsubnet(vpc, 8, 100..102)`) don't share one covering CIDR.
- **Jobs and Flux:** a Job's pod template can't be changed in place. Flux's `kustomize.toolkit.fluxcd.io/force: enabled` annotation recreates the Job when its spec changes. With `wait: true`, Flux counts a Job as healthy once it completes and fails the Kustomization if the Job fails. The `backend` Flux Kustomization has `timeout: 5m` and `retryInterval: 2m`.
- **Today's backend** (slice 4): standard library only; `newHandler(getenv)`; the Dockerfile copies only `go.mod` and `main.go`; final image `distroless/static` nonroot; memory limit 64Mi; readiness and liveness probes on `/healthz`.
- **Lint:** `scripts/lint-cluster-vars.env` must hold a lint value for every new `${var}`.

## Approaches considered

**Who creates and changes the `items` table**

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | **The backend migrates its own schema at start-up** from SQL files built into the binary, behind an advisory lock; `app` owns schema `app` | Schema changes ship with the code that needs them, so there's nothing extra to deploy. `app` can change tables in its own schema, but nothing outside it. |
| B | The database-setup Job creates the tables with the master password; `app` gets row rights only | The app has the least rights, but every schema change goes through the Job and the master password. |
| C | A separate migration Job built from the backend image, run before the Deployment | Same rights as A, plus ordering machinery (a second Job, or a separate Flux app). |

**How the setup Job fits next to the backend**

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | **The Job lives in the backend app and runs the backend image in `setup-db` mode.** The backend retries its login at start-up until the Job is done. | Keeps slice 4's layout and reuses one image, one driver and one TLS path. Costs about 30 lines of admin code in the binary, which can't do anything without the master password, and up to a minute of not-Ready on the first deploy. |
| B | A separate `backend-db` Flux app that `backend` depends on | Strict order, and a failed Job shows as its own failed app. But the `backend` namespace would have to move out of the backend app, breaking ADR-0019's rule that a namespace lives in the app that owns it. |
| C | Like A, but the Job runs `psql` from the official Postgres image, with SQL in a ConfigMap | Plain SQL and no admin code in the app. Costs a second image to pin and scan, and a second place that must get TLS verification right. |

**Data across a destroy:** no final snapshot *(user's choice)*. The alternative kept data but billed snapshot storage during pauses and needed restore wiring with a snapshot name that changes on every destroy.

## The design

### Files (indicative; the plan fixes them)

```
terraform/modules/rds/                                # new: wraps terraform-aws-modules/rds/aws
terraform/envs/dev/infra/{main.tf,outputs.tf,tests/infra.tftest.hcl}
terraform/envs/dev/platform/main.tf
gitops/infrastructure/system-configs/cluster-secret-store.yaml
gitops/apps/backend/base/                             # + serviceaccount, externalsecret, job; deployment, networkpolicy changed
services/backend/                                     # db, migrations, items, setup-db, CA bundle, tests
services/frontend/index.html
.github/workflows/checks.yml                          # Postgres service for go test
scripts/lint-cluster-vars.env
docs/design.md, docs/adr/0009-…, docs/adr/0020-…, docs/runbooks/wipe-account.md
```

### `infra`

- **`modules/rds`** wraps `terraform-aws-modules/rds/aws` *(my call: the house pattern, as `vpc`, `eks`, `ecr` and `nlb` do)*.
  - Inputs: name, VPC ID, the isolated subnet IDs, the security group allowed in (the cluster primary SG), instance class, and the prod switches `multi_az`, `deletion_protection` and `skip_final_snapshot` *(my call: only the switches design.md or the user named)*.
  - Engine `postgres`, `engine_version` set to the newest major RDS offers in eu-central-1 at build time, `auto_minor_version_upgrade = true`.
  - Database `app`; `manage_master_user_password = true`; `iam_database_authentication_enabled = true`; storage encrypted; `publicly_accessible = false`; single-AZ.
  - `backup_retention_period = 7`; automated backups deleted with the instance.
  - A DB subnet group on the isolated subnets. A security group whose only ingress rule is TCP 5432 from the cluster primary security group.
- **Dev values:** `multi_az = false`, `deletion_protection = false`, `skip_final_snapshot = true`.
- **Tier table:** each row gains `rds_instance_class`: S `db.t4g.micro`, M `db.t4g.medium`, L `db.m7g.large` (design.md). The comment "Slice 6 adds RDS and Valkey fields" becomes Valkey only.
- **Outputs:** `db_address`, `db_name`, `db_resource_id`, `db_master_secret_arn`.

### `platform`

- **Backend role:** trusted by `pods.eks.amazonaws.com` (`sts:AssumeRole`, `sts:TagSession`). Its only permission is `rds-db:connect` on `arn:aws:rds-db:${region}:${account}:dbuser:${db_resource_id}/app`. A Pod Identity association binds it to service account `backend` in namespace `backend`.
- **ESO role:** the policy's `Resource` gains `db_master_secret_arn` next to the `<project>-dev/*` pattern.
- **Trust conditions on both roles:** Pod Identity session tags limit each role to its cluster and to the namespace of the pod that assumes it: `backend` for the backend's role, `external-secrets` for ESO's *(ESO's controller assumes the role, not the namespace that owns an ExternalSecret)*. The builder takes the exact condition keys from AWS's Pod Identity docs.
- **`module.flux` `depends_on`** gains the backend association, as it already has ESO's.
- **`cluster-vars`** gains `db_address`, `db_name` and `db_master_secret_arn`.

### `system-configs`

The ClusterSecretStore gains `conditions` that allow only namespace `backend`.

### Backend app (`gitops/apps/backend/base`)

- **ServiceAccount `backend`** with `automountServiceAccountToken: false`. The Deployment uses it.
- **ExternalSecret `db-master`:** store `aws-secrets-manager`, remote key `${db_master_secret_arn}`, properties `username` and `password` copied into Secret `db-master`. Refreshed hourly, so a rotated password reaches the next Job run.
- **Job `setup-db`:**
  - Runs the backend image with argument `setup-db`.
  - Env: `POSTGRES_ENDPOINT=${db_address}`, `POSTGRES_DB=${db_name}`, plus the master user name and password from Secret `db-master`.
  - Same restricted security context as the Deployment; no ServiceAccount token.
  - Carries `kustomize.toolkit.fluxcd.io/force: enabled`, so a new image tag recreates it and it runs again.
  - No TTL. A deleted Job would be recreated, and so re-run, at every Flux reconcile.
  - A failed Job turns the `backend` Flux app red, and `frontend` waits behind it *(my call: a failed setup is a real fault worth seeing)*. On the first deploy the Job's pod waits for ESO to create `db-master`. That wait doesn't count against `backoffLimit`, but the builder makes sure `backoffLimit` and the Kustomization's `timeout` don't turn it into a failure.
  - The overlay's existing `images:` entry for `backend` sets its tag too.
- **Deployment:**
  - New env: `POSTGRES_ENDPOINT=${db_address}`, `POSTGRES_DB=${db_name}`, `POSTGRES_USER=app`, `AWS_REGION=${region}`.
  - A `startupProbe` on `/healthz` gives start-up about 5 minutes, because the backend listens only after its migrations. Liveness and readiness stay on `/healthz`.
- **NetworkPolicies:**
  - **`allow-postgres`:** egress TCP 5432 to `${vpc_cidr}`, for the backend pods and the Job's pods *(my call: the isolated subnets have no single CIDR and RDS's IP can move; RDS's security group guards the other end)*.
  - **`allow-pod-identity`:** egress TCP 80 to `169.254.170.23/32`, for the backend pods only.

### Backend (`services/backend`)

- **New dependencies,** the first beyond the standard library: `pgx` v5 (with `pgxpool`), and `aws-sdk-go-v2`'s `config` and `feature/rds/auth`.
- **Postgres off:** if `POSTGRES_ENDPOINT` is unset, the backend runs without a database. `/api/status` shows postgres `off`, and the items API returns 503. Local `go run` and the slice 4 tests keep working.
- **Connection:**
  - A `pgxpool` pool to `POSTGRES_ENDPOINT:5432`, database `POSTGRES_DB`, user `POSTGRES_USER`.
  - TLS verifies the server against the AWS RDS global CA bundle, which is committed in the repo and embedded with `go:embed`, plus the host name.
  - A `BeforeConnect` hook sets the password to a fresh `auth.BuildAuthToken` result for each new connection.
  - The store code takes a `*pgxpool.Pool`, so tests can hand it one built from `TEST_DATABASE_URL` with password auth.
- **Start-up (serve mode):**
  1. Connect and migrate. Connection and login errors are logged and retried with backoff, because the Job may not have run yet; the startupProbe bounds the wait.
  2. A migration error is logged, and the process exits with status 1.
  3. Only then listen on `:8080`.
- **Migrations:**
  - Files `migrations/NNN_<name>.sql`, embedded, applied in numeric order.
  - Table `app.schema_migrations (version int primary key, applied_at timestamptz not null default now())`. Migrations and queries name schema `app` explicitly *(my call: if `setup-db` ever half-ran, an unqualified name would fall through to `public`)*.
  - A session-level advisory lock with a fixed key is held while applying. Each file and its version row commit in one transaction. Applied versions are skipped.
  - `001_items.sql`: table `app.items (id bigint generated always as identity primary key, name text not null, created_at timestamptz not null default now())`, with a check that `name` is 1–200 characters.
- **Items API:**
  - `GET /api/items` returns 200 and a JSON array of `{"id", "name", "created_at"}`, newest first, at most 100 *(my call)*.
  - `POST /api/items` takes `{"name": "…"}`. The name is trimmed and must be 1–200 characters *(my call)*. Success returns 201 and the item.
  - Bad JSON or a bad name returns 400 with `{"error": "…"}`. The body is capped at 4 KiB.
  - Database errors return 503.
- **`/api/status`:** postgres is `off` when unset, `ok` when `SELECT 1` answers within 2 seconds, and `failing` otherwise. Valkey and S3 are unchanged until slice 6. `/healthz` never touches the database, so a database outage doesn't restart pods.
- **`setup-db` mode:** connects as the master user over the same verified TLS and runs one transaction. Every statement is safe to re-run:
  1. Create role `app` with `LOGIN`, if it's missing.
  2. `GRANT rds_iam TO app`.
  3. Grant `app` to the current (master) user, so the master can create a schema owned by `app`.
  4. `CREATE SCHEMA IF NOT EXISTS app AUTHORIZATION app`.
  5. `REVOKE CREATE ON SCHEMA public FROM PUBLIC`.
  6. `GRANT CONNECT` on the database to `app`.

  It exits 0 on success and 1 on failure. `app`'s default `search_path` (`"$user", public`) resolves to schema `app`.
- **Logs:** never a token or a password.
- **Dockerfile:** copies everything the build needs (`go.sum`, the migrations, the CA bundle). Nothing else changes.

### Frontend (`services/frontend/index.html`)

- The status panel now shows `ok`, `failing` or `off`.
- An items list, newest first.
- An "add item" form: one text input with `maxlength="200"` and a submit button. It posts with `fetch`, then reloads the list, and shows errors inline.
- Item names are inserted with `textContent`, never as HTML. There's still no framework and no build step.

### CI and tests

- **`checks.yml`:** the job that runs `make test` gets a Postgres service container, `postgres:<major>-alpine` pinned by digest at the same major as RDS, and `TEST_DATABASE_URL`. Go tests that need it skip with a message when it's unset, so local runs without Postgres still pass; CI always sets it.
- **Go tests against Postgres:**
  - Migrations apply once, and a second run is a no-op.
  - Two concurrent runners both succeed, and each version is applied once.
  - A broken migration returns an error and leaves no version row.
  - `setup-db` run twice, as a `CREATEROLE` non-superuser with a stand-in `rds_iam` role, succeeds both times. Afterwards `app` owns schema `app`, can't create in `public` and can't create roles.
  - Items: create and list, newest-first order, the 100-item cap.
  - Status `ok`, and `failing` with a pool pointed at a closed port.
- **Go tests without Postgres:**
  - Postgres off: items return 503 and status shows `off`.
  - Item validation: empty, whitespace-only and 201-character names, bad JSON, and an oversized body.
  - The embedded CA bundle parses, and the TLS config carries it plus the server name.
- **`infra` emulator test:** engine `postgres`; not public; IAM auth on; storage encrypted; 7-day backups; dev's `skip_final_snapshot`, `deletion_protection` and `multi_az`; subnet group on the isolated subnets; one SG ingress rule, 5432 from the cluster SG; instance class from the tier.

### Docs

- **New ADR-0020:** the backend applies its own migrations at start-up *(user's choice A)*, with B and C as the alternatives.
- **ADR-0009:** a dated update saying the Job runs the backend image's `setup-db` mode and also creates schema `app` owned by `app`.
- **design.md:**
  - RDS gains "no final snapshot in dev *(user's choice)*".
  - The three slice 4b items leave "Parked for later".
  - Facts from the live run are added.
- **`docs/runbooks/wipe-account.md`:** the leftover sweep also checks for RDS snapshots, automated backups and `rds!db-` secrets.

## Done when

On the sandbox, with Flux following the branch (`TF_VAR_flux_branch=slice-4b-database`), and every apply, push and cluster write approved by the user first:

1. `make lint` and `make test` pass locally and in CI, and CI ran the Postgres tests instead of skipping them.
2. `infra` and `platform` applied (this rebuilds the sandbox); the user re-confirmed the SNS email; a second `make plan` shows no changes in either.
3. `make images` pushed and the tags are committed. Every Flux Kustomization is Ready, Job `setup-db` is Complete, and the backend pods are Ready.
4. From a temporary pod in the VPC, through the NLB:
   - `POST /api/items` returns 201;
   - `GET /api/items` lists the new item first;
   - `/api/status` shows postgres `ok`.

   Through `kubectl port-forward` to the frontend, the page lists items and the form adds one.
5. **No password in the backend:** the Deployment references no Secret; only the Job uses `db-master`; the backend's logs hold no password or token.
6. **Least privilege:**
   - An IAM policy simulation allows the backend role `rds-db:connect` on `…/app` and denies it for the master user.
   - Checked as the master user: `app` owns schema `app`; it can't create in `public`; it has no `CREATEROLE` and isn't a superuser; it's a member of `rds_iam`.
7. **TLS:** `pg_stat_ssl` shows SSL on for every `app` connection.
8. **Re-runs:**
   - A backend `rollout restart` applies no migration, and the items are still there.
   - A deleted Job is recreated by Flux (after a manual `flux reconcile`, since the interval is 1h) and completes again.
9. **ESO scope:**
   - An ExternalSecret in another namespace that names the store is refused.
   - IAM simulation denies ESO's role on an `rds!` ARN other than this one.
10. **Clean up:** nothing is left over from the hand checks, and `make plan` is clean.
11. **After the merge:** `platform` re-applied with `flux_branch` back at master, Flux Ready at master.

## Left to the builder

- **Exact versions:** the Postgres major, the newest RDS offers in eu-central-1, with its parameter group family; `terraform-aws-modules/rds`; `pgx`; the `aws-sdk-go-v2` modules; the CI Postgres image digest.
- **RDS details:** storage size and autoscaling, the master user name, the parameter group, `apply_immediately`.
- **Code layout:** the file split inside `services/backend`, and how the CA bundle is fetched and refreshed (a committed file with its source URL noted).
- **Timing:** retry and backoff, the startupProbe window, and whether the `backend` Kustomization's `timeout` needs raising for the first deploy.
- **Sizing:** pool size, and the backend's requests and limits (64Mi will likely need raising for the AWS SDK).
- **Job settings:** `restartPolicy` and `backoffLimit`.
- **Pod Identity trust:** the exact session-tag condition keys.
- **Emulator:** whether it can create the RDS instance (override or documented skip).
- **trivy:** RDS findings get a fix or a justified `#trivy:ignore`, as the SNS topic has.

## Calls made without asking

- `modules/rds` wraps the community module (house pattern), with only the `multi_az`, `deletion_protection` and `skip_final_snapshot` switches.
- Database `app`, role `app`, schema `app`; port 5432.
- Item fields `id`, `name`, `created_at`. Names are 1–200 characters after trimming, the list is capped at 100 newest, and the body at 4 KiB.
- Postgres egress allowed to the VPC CIDR on 5432, not per subnet.
- A login error at start-up is retried; a migration error exits.
- The status check is `SELECT 1` with a 2-second timeout; `/healthz` stays independent of the database.
- The AWS RDS CA bundle is committed and embedded.
- Postgres tests skip locally when `TEST_DATABASE_URL` is unset; CI always runs them. A stand-in `rds_iam` role plus a `CREATEROLE` non-superuser is the test's model of RDS; live check 6 is the real proof.
- Tables are named with schema `app` explicitly, not through `search_path`.
- A failed setup Job blocks `backend` (and so `frontend`) in Flux.
- ESO's trust condition names ESO's own namespace, not `backend`.
- A new ADR-0020 records the migration choice.
