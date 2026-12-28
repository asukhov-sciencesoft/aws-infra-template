# Slice 4b: RDS, IAM database login and the items list — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add RDS PostgreSQL with IAM database login, a backend that migrates its own schema and serves an items API, the database-setup Job, and the frontend's items list. Prove all of it on a rebuilt sandbox.

**Architecture:**
- **`infra`** gains RDS in the isolated subnets, through `modules/rds`, reachable only from the cluster primary security group.
- **`platform`** gives the backend a Pod Identity role that may only `rds-db:connect` as `app`, lets ESO read the RDS master secret, and hands the endpoint to Flux through `cluster-vars`.
- **In the `backend` namespace:**
  1. An ExternalSecret copies the master credentials.
  2. Job `setup-db` (the backend image) creates role `app` and schema `app`.
  3. The backend retries its IAM login until that's done, applies its embedded migrations, then serves.

**Tech Stack:** Terraform 1.17.2 (`hashicorp/aws` `~> 6.74`), `terraform-aws-modules/rds/aws`; Go 1.27.5 with `pgx` v5 and `aws-sdk-go-v2` (`config`, `feature/rds/auth`); Flux 2.10.x; ESO 3.0.0 (`external-secrets.io/v1`); Postgres service container in GitHub Actions; AWS Emulator (the version in `scripts/emulator/Dockerfile`).

**Spec:** [`docs/superpowers/specs/2026-12-28-slice-4b-database-design.md`](../specs/2026-12-28-slice-4b-database-design.md)

## Global Constraints

**Git and GitHub**
- Branch `slice-4b-database` (exists; the spec is committed). `master` is protected: the work lands through a PR with green `secrets`, `lint` and `emulator-test` checks. The user merges.
- **Never committed:** the AWS account ID, any real ARN, the RDS endpoint, the alert email, any `account.auto.tfvars`, `*.tfstate`, `*_override.tf`.
- **No push, `terraform apply`, ECR push or `kubectl` write on the live cluster without the controller passing on the user's explicit go-ahead** for that step.

**Tools**
- Run everything through `mise exec --`. Real-AWS steps also need `AWS_PROFILE=AI_default_env_for_devops` and `AWS_REGION=eu-central-1`. If Terraform can't read the `aws login` credentials, run `eval "$(aws configure export-credentials --format env)"` first. `aws` and `docker` (with `buildx`) come from the host.

**Terraform** (unchanged from slice 4)
- `required_version = ">= 1.10"`; only the providers a directory uses.
- Modules have no `provider` blocks and no `tags` inputs. Files are `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, and every variable and output has a `description`.
- Every `*.tftest.hcl` starts with the `allowed_account_ids = ["000000000000"]` provider block. Test values: project `tpl`, account `000000000000`. `platform` gets no tests (ADR-0015).
- trivy: never raise the threshold or skip a directory. An accepted finding gets an inline `#trivy:ignore:<ID>` with a one-line reason.

**Pins:** every new module, Go module, image and chart is pinned to an exact version, the latest stable on the day of the task, and named in the commit message. Images are also pinned by digest. The kubeconform CRD catalog stays at commit `b47880ea17febcd167ee477066b2dee882a5c37a`.

**Names and values (from the spec)**
- **Database:** `app`; role `app`; schema `app`; port 5432. Tables are always written schema-qualified (`app.items`, `app.schema_migrations`).
- **RDS:**
  - Engine `postgres`, `engine_version` = the newest major only (for example `"18"`), `auto_minor_version_upgrade = true`.
  - `manage_master_user_password = true`, `iam_database_authentication_enabled = true`, `storage_encrypted = true`, `publicly_accessible = false`.
  - `backup_retention_period = 7`; automated backups deleted with the instance.
  - DB subnet group on the isolated subnets. Security group ingress is only TCP 5432 from the cluster primary security group.
- **Dev switches:** `multi_az = false`, `deletion_protection = false`, `skip_final_snapshot = true`.
- **Tier `rds_instance_class`:** S `db.t4g.micro`, M `db.t4g.medium`, L `db.m7g.large`.
- **`infra` outputs:** `db_address`, `db_name`, `db_resource_id`, `db_master_secret_arn`. New **`cluster-vars` keys:** `db_address`, `db_name`, `db_master_secret_arn`.
- **Backend IAM:** role `<project>-dev-backend`, only `rds-db:connect` on `arn:aws:rds-db:<region>:<account>:dbuser:<db_resource_id>/app`, associated with service account `backend` in namespace `backend`.
- **ESO IAM:** the existing `<project>-dev/*` pattern plus exactly `db_master_secret_arn`. Its trust condition names namespace `external-secrets`; the backend's names `backend`.
- **Env:**
  - Serve mode: `POSTGRES_ENDPOINT` (host), `POSTGRES_DB`, `POSTGRES_USER`, `AWS_REGION`.
  - Setup mode adds `POSTGRES_MASTER_USER` and `POSTGRES_MASTER_PASSWORD`.
  - `POSTGRES_ENDPOINT` unset means Postgres is off.
- **Kubernetes:** ExternalSecret and Secret `db-master` (keys `username`, `password`). Job `setup-db`; its pods are labelled `app.kubernetes.io/name: setup-db`, and the backend runs it with argument `setup-db`.
- **API:**
  - `GET /api/items` returns 200 and the newest 100, as JSON `[{"id","name","created_at"}]` (`[]` when empty).
  - `POST /api/items` takes `{"name"}`; the name is trimmed and must be 1–200 characters, counted as runes. Success returns 201 and the item.
  - Errors: 400 for bad JSON or a bad name; 413 for a body over 4096 bytes; 503 when Postgres is off or failing. Every error body is `{"error": "<message>"}`.
- **Status:** postgres is `off`, `ok` (`SELECT 1` within 2 s) or `failing`. Valkey and S3 keep `off`/`configured`. `/healthz` never touches the database.
- **Tests:**
  - `TEST_DATABASE_URL` is a superuser URL. Postgres tests `t.Skip("TEST_DATABASE_URL unset")` without it, and never use `t.Parallel()`, because roles are cluster-wide.
  - CI's Postgres image is `postgres:<same major as RDS>-alpine`, pinned by digest.
  - The test Postgres (local and CI) runs with `POSTGRES_HOST_AUTH_METHOD=trust`, so no URL or file carries a password. The betterleaks pre-commit hook blocks credential URIs.
- **CA bundle:** `https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem`, committed at `services/backend/certs/rds-global-bundle.pem`.
- **Container security** (unchanged): `runAsNonRoot`, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, drop ALL capabilities, `readOnlyRootFilesystem: true`, and pods set `automountServiceAccountToken: false`.

## Review Focus

1. **Non-ASCII item names.** A 200-character name of `é` must be accepted by the API and by the table's check, because both count characters, not bytes. Test: Task 4, `TestItemsPostgres` (the `é` case).
2. **A name containing HTML** must show literally on the page and never render. Test: Task 5, Step 2 (`<b>bold</b>` shows its tags).
3. **Connections opened long after start-up** need a fresh token each time. The pool reopens connections at least hourly, and a token lasts 15 minutes. Test: Task 4, `TestPoolConfigTokenPerConnect`; Task 8, Step 9 checks again more than 65 minutes after the last restart.
4. **The first deploy's order** is ESO → Secret → Job → backend login. It must end Ready without a Failed Job. Test: Task 8, Step 6 records Job attempts and the time to Ready.
5. **Database unreachable while serving.** `/api/status` must answer `failing` within about 2 s, items must return 503 quickly, and `/healthz` must stay 200. Test: Task 4, `TestStatusFailing` and `TestItemsValidation` (closed-port pool).

---

### Task 1: `infra`: RDS module, tier field, outputs

**Files:**
- Create: `terraform/modules/rds/{main,variables,outputs,versions}.tf`, `terraform/modules/rds/tests/main.tftest.hcl` (plus `tests/readback/` if needed)
- Modify: `terraform/envs/dev/infra/{main,outputs}.tf`, `terraform/envs/dev/infra/tests/infra.tftest.hcl`, `docs/design.md`, `docs/runbooks/wipe-account.md`

**Interfaces:**
- **Produces:**
  - Module `rds`. Inputs: `name`, `vpc_id`, `subnet_ids` (list), `allowed_security_group_id`, `instance_class`, `multi_az`, `deletion_protection`, `skip_final_snapshot`. The three switches have **no defaults**: every environment states them. Outputs: `address`, `db_name`, `resource_id`, `master_secret_arn`, `security_group_id`.
  - `infra` outputs `db_address`, `db_name`, `db_resource_id`, `db_master_secret_arn`; `tier` gains `rds_instance_class`.
  - **Report the Postgres major chosen.** Task 3 pins CI's image to it.

- [ ] **Step 1: Find the newest major.** Run `aws rds describe-db-engine-versions --engine postgres --region eu-central-1 --query 'DBEngineVersions[].EngineVersion'`, read-only, with the sandbox credentials. Use the highest major. If it has no `db.t4g.micro` offering (`describe-orderable-db-instance-options`), take the next one down and say why in the report.
- [ ] **Step 2: Write the failing module test** in `modules/rds/tests/main.tftest.hcl`. It builds a VPC with two subnets and a security group as fixtures (or reuses `modules/vpc`), and asserts:
  - the engine is `postgres` and the version is the major from Step 1
  - IAM auth on, storage encrypted, not public, 7-day backups, auto minor upgrades on
  - the switches pass through
  - the DB subnet group holds exactly the given subnets
  - the security group has exactly one ingress rule: TCP 5432 from `allowed_security_group_id`
  - `master_secret_arn` is not empty

  Assert on module outputs. Settings the community module doesn't output are read back with a `data "aws_db_instance"` helper under `tests/readback`, as `modules/ecr/tests/readback` does.
- [ ] **Step 3: Run** `mise exec -- make test` → FAIL (module missing).
- [ ] **Step 4: Implement `modules/rds`.**
  - It wraps `terraform-aws-modules/rds/aws`, pinned exact, with the Global Constraints values.
  - The engine major sits in one place in the module, and the parameter group family is derived from it.
  - The security group and its single ingress rule (`aws_vpc_security_group_ingress_rule`, with a description) are created in the module.
  - Storage size, autoscaling, the master user name, `apply_immediately` and parameters are your call. Note each in the report.
- [ ] **Step 5: Wire it into `infra`.**
  - `module "rds"`:
    - `subnet_ids = module.vpc.isolated_subnet_ids`
    - `allowed_security_group_id = module.eks.cluster_primary_security_group_id`
    - `instance_class = local.tiers[var.size_tier].rds_instance_class`
    - the dev switches
  - Tier rows gain `rds_instance_class`. The comment becomes "Slice 6 adds Valkey fields per tier."
  - Add the four outputs, with descriptions.
  - Add to `infra.tftest.hcl` `run "apply"`:
    - `output.tier.rds_instance_class == "db.t4g.micro"`
    - each of the four outputs is non-empty
    - `module.rds.security_group_id != ""`
- [ ] **Step 6: Emulator gaps.** If the emulator can't create the instance (for example, the managed master password), use `override_resource` or `override_module` on the narrowest target. Comment it with the failing call and any upstream issue (ADR-0015). Keep the asserts on planned values. Never drop an assert silently: list each change in the report.
- [ ] **Step 7: Docs.**
  - `docs/design.md`, RDS bullet: "single-AZ, 7 days of backups, no deletion protection, **no final snapshot in dev** *(user's choice, 2026-12-28)*".
  - `docs/runbooks/wipe-account.md`, section 5, adds three checks, each with "empty expected":
    - `aws rds describe-db-snapshots --snapshot-type manual`
    - `aws rds describe-db-instance-automated-backups`
    - `aws secretsmanager list-secrets --filters Key=name,Values='rds!'`
- [ ] **Step 8: Run** `mise exec -- make test && mise exec -- make lint` → PASS. trivy findings on RDS are fixed, or ignored inline with a reason.
- [ ] **Step 9: Commit** `feat(infra): RDS PostgreSQL module (IAM auth, managed master password, isolated subnets), tier instance class, db outputs`. Name the module version and the Postgres major.

### Task 2: `platform`: backend Pod Identity, ESO's RDS secret, trust conditions

**Files:**
- Modify: `terraform/envs/dev/platform/main.tf`, `docs/design.md` (Parked for later)

**Interfaces:**
- **Consumes:** Task 1's `db_address`, `db_name`, `db_resource_id`, `db_master_secret_arn` through `local.infra`.
- **Produces:** `cluster-vars` keys `db_address`, `db_name`, `db_master_secret_arn`; role `<project>-dev-backend` bound to `backend/backend`.

- [ ] **Step 1: Read AWS's EKS Pod Identity docs** for the trust-policy conditions that limit a role to one cluster and namespace (the session tags it sets, such as `kubernetes-namespace` and `eks-cluster-name`, and any `aws:SourceArn`/`aws:SourceAccount` keys). Put the page URL in a comment above the first trust policy. Build the cluster ARN as `arn:aws:eks:${var.region}:${var.aws_account_id}:cluster/${local.infra.cluster_name}` if a key needs it.
- [ ] **Step 2: Implement** with plain resources, following the ESO trio already in `main.tf`:
  - `aws_iam_role.backend` (`${var.project}-dev-backend`): trust `pods.eks.amazonaws.com`, `sts:AssumeRole` and `sts:TagSession`, with conditions for cluster and namespace `backend`.
  - `aws_iam_role_policy.backend` (`connect-as-app`): `rds-db:connect` on `arn:aws:rds-db:${var.region}:${var.aws_account_id}:dbuser:${local.infra.db_resource_id}/app`.
  - `aws_eks_pod_identity_association.backend`: namespace `backend`, service account `backend`.
  - ESO:
    - The trust gains conditions for cluster and namespace `external-secrets`.
    - The policy's `Resource` becomes the existing pattern plus `local.infra.db_master_secret_arn`.
    - Drop the "slice 4b adds…" comment.
  - `module "flux"`: `depends_on` gains `aws_eks_pod_identity_association.backend`.
  - `cluster_vars` gains `db_address`, `db_name`, `db_master_secret_arn`.
- [ ] **Step 3: Docs.** Remove the "Slice 4b: scope the External Secrets role's trust policy…" line from design.md's Parked for later.
- [ ] **Step 4: Run** `mise exec -- make lint` → PASS. The real plan runs in Task 8.
- [ ] **Step 5: Commit** `feat(platform): backend Pod Identity (rds-db:connect as app), ESO reads the RDS master secret, trust scoped by cluster and namespace`.

### Task 3: Backend database layer: migrations, `setup-db` SQL, Postgres in CI

**Files:**
- Create: `services/backend/{migrate.go,setupdb.go,db_test.go,migrations/001_items.sql}`, `docs/adr/0020-backend-runs-its-own-migrations.md`
- Modify: `services/backend/{go.mod,go.sum}`, `.github/workflows/checks.yml`, `docs/design.md` (ADR table)

**Interfaces:**
- **Consumes:** the Postgres major from Task 1's report (the controller passes it on).
- **Produces:**
  - `//go:embed migrations/*.sql` as `var migrationFiles embed.FS`.
  - `func migrate(ctx context.Context, pool *pgxpool.Pool, files fs.FS) (applied int, err error)`.
  - `func setupDB(ctx context.Context, conn *pgx.Conn) error`.
  - Test helpers in `db_test.go`: `testDB(t) (superURL, dbName string)` creates a fresh database owned by a stand-in master and drops it on cleanup. `appPool(t, ...) *pgxpool.Pool` is a pool logged in as `app` (trust auth, so no password).

- [ ] **Step 1: The test harness** in `db_test.go`. `TEST_DATABASE_URL` is a superuser URL, and the tests skip without it. The helpers mirror RDS:
  - role `rds_iam` (NOLOGIN)
  - role `tester_master` with `LOGIN CREATEROLE`, no superuser, holding `rds_iam` `WITH ADMIN OPTION`
  - a fresh database per test, `OWNER tester_master`, dropped in `t.Cleanup`
- [ ] **Step 2: Write the failing tests:**
  - `TestSetupDBIdempotent`: `setupDB` as `tester_master`, run twice, returns nil both times. Then, as superuser:
    - `app` owns schema `app`
    - `has_schema_privilege('app','public','CREATE')` is false
    - `app`'s `rolcreaterole` and `rolsuper` are false
    - `pg_has_role('app','rds_iam','member')` is true
  - `TestMigrateOnce`: after `setupDB`, `migrate` as `app` returns `applied == 1`, and a second call returns 0. `app.items` exists, owned by `app`.
  - `TestMigrateConcurrent`: two goroutines with separate `app` pools call `migrate` together. Both return nil, `app.schema_migrations` has one row per file, and the two `applied` counts sum to the file count.
  - `TestMigrateBroken`: `fstest.MapFS` with `001_ok.sql` (creates a table) and `002_bad.sql` (`SELEC 1`). `migrate` returns an error; version 1 is recorded, version 2 isn't, and 002's changes are absent.
  - `TestMigrateBadFilename`: a file that isn't `NNN_<name>.sql` → error, nothing applied.
- [ ] **Step 3: Run** them against a local Postgres:

  ```sh
  docker run -d --rm --name pg4b -p 55432:5432 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:<major>-alpine
  TEST_DATABASE_URL=postgres://postgres@127.0.0.1:55432/postgres?sslmode=disable \
    mise exec -- go -C services/backend test ./...
  ```

  → FAIL (undefined functions). Without the variable, the same command passes, with the tests reported as skipped.
- [ ] **Step 4: Implement:**
  - **`setupDB`:** one transaction (`pgx.BeginFunc`) running the spec's six steps in order:
    1. create role `app` LOGIN if missing (a `DO` block)
    2. `GRANT rds_iam TO app`
    3. `GRANT app TO CURRENT_USER`
    4. `CREATE SCHEMA IF NOT EXISTS app AUTHORIZATION app`
    5. `REVOKE CREATE ON SCHEMA public FROM PUBLIC`
    6. `GRANT CONNECT` on `current_database()` to `app` (through `format('%I')` in a `DO` block)
  - **`migrate`:**
    1. Acquire one connection and take `pg_advisory_lock(<fixed int64 constant, commented>)` on it.
    2. Create `app.schema_migrations` if missing.
    3. Parse versions from `NNN_<name>.sql`, sorted numerically; reject duplicates and bad names before applying anything.
    4. For each unapplied version, run the file and `INSERT` its version in one transaction.
    5. Unlock (deferred), return the applied count.
  - **`001_items.sql`:** `CREATE TABLE app.items (id bigint generated always as identity primary key, name text not null check (char_length(name) between 1 and 200), created_at timestamptz not null default now());`
  - **Dependency:** `github.com/jackc/pgx/v5`, pinned.
- [ ] **Step 5: Run** Step 3's command → PASS. Run it again with `-count=3` to shake out leftover roles or databases → PASS. Stop the container.
- [ ] **Step 6: CI.** In `checks.yml`, the `emulator-test` job gets:
  - `services.postgres`: `postgres:<major>-alpine@sha256:…`, env `POSTGRES_HOST_AUTH_METHOD: trust`, ports `5432:5432`, and a `pg_isready` health check in `options`
  - job env `TEST_DATABASE_URL: postgres://postgres@localhost:5432/postgres?sslmode=disable`

  Change nothing else in the workflow.
- [ ] **Step 7: ADR-0020** "The backend applies its own schema migrations at start-up", in ADR-0019's format, dated 2026-12-28:
  - **Context:** who changes the schema once `app` logs in by IAM.
  - **Decision:** embedded numbered SQL, an advisory lock, a pod that exits on a failed migration, a ~40-line runner, `app` owning schema `app`.
  - **Alternatives:** B (the Job creates the tables, `app` gets row rights only) and C (a separate migration Job), each with pros and cons as in the spec.
  - **Consequences:** includes "no down migrations; a project can move to a migration library later".

  Add its row to design.md's ADR table.
- [ ] **Step 8: Run** `mise exec -- make lint` → PASS.
- [ ] **Step 9: Commit** `feat(backend): embedded schema migrations with an advisory lock, setup-db SQL, Postgres tests in CI` (name pgx and the image digest).

### Task 4: Backend serving: IAM login over TLS, items API, status, start-up, `setup-db` mode

**Files:**
- Create: `services/backend/{db.go,items.go,items_test.go,certs/rds-global-bundle.pem}`
- Modify: `services/backend/{main.go,main_test.go,go.mod,go.sum,Dockerfile}` (and `.dockerignore` if it filters the new files)

**Interfaces:**
- **Consumes:** Task 3's `migrate`, `migrationFiles`, `setupDB`, `testDB`, `appPool`.
- **Produces:**
  - `type tokenFunc func(ctx context.Context) (string, error)`.
  - `func tlsConfig(host string) (*tls.Config, error)`: the embedded bundle as `RootCAs`, `ServerName: host`, `MinVersion: tls.VersionTLS12`.
  - `func poolConfig(host, db, user string, token tokenFunc) (*pgxpool.Config, error)`: port 5432, TLS from `tlsConfig`. `BeforeConnect` sets `Password` from `token`.
  - `func iamToken(creds aws.CredentialsProvider, host, region, user string) tokenFunc`: wraps `auth.BuildAuthToken(ctx, host+":5432", region, user, creds)`.
  - `func newHandler(pool *pgxpool.Pool, getenv func(string) string) http.Handler`: a nil pool means Postgres is off.
  - Image: `/backend` serves by default; `/backend setup-db` runs the setup and exits.

- [ ] **Step 1: Fetch the CA bundle** from the Global Constraints URL to `certs/rds-global-bundle.pem`. Note its sha256 for the commit message, and add a one-line comment in `db.go` naming the URL. Embed it with `go:embed`.
- [ ] **Step 2: Write the failing tests:**
  - `TestTLSConfig`: the bundle parses to at least one certificate; `ServerName` is the host; `InsecureSkipVerify` is false.
  - `TestPoolConfigTokenPerConnect`: a counting fake `tokenFunc` returns `tok-1`, `tok-2`. Calling `cfg.BeforeConnect(ctx, cfg.ConnConfig)` twice leaves `Password == "tok-2"` and a call count of 2. `ConnConfig` has port 5432, user `app` and a `TLSConfig` with `ServerName` = host.
  - `TestStatus` (update): a nil pool gives postgres `off`; valkey and s3 behave as before.
  - `TestStatusFailing`: a pool on `127.0.0.1:1` (password auth, no TLS) gives postgres `failing` in under 3 s; `/healthz` returns 200.
  - `TestItemsOff`: with a nil pool, `GET` and `POST /api/items` return 503 with a JSON `error`.
  - `TestItemsValidation`, on the closed-port pool:
    - 400 for `{}`, `{"name":""}`, `{"name":"   "}`, a 201-rune name, `not json`
    - 413 for a body over 4096 bytes
    - a valid name returns 503, which proves validation runs before the database
  - `TestItemsPostgres`, on `appPool` after `setupDB` and `migrate`:
    - `POST {"name":"  first  "}` returns 201 with `name == "first"`
    - a second POST, then `GET` lists newest first
    - a 200-character `é` name returns 201
    - after 105 inserts, `GET` returns 100
    - an empty table returns `[]`, not `null`
    - status shows postgres `ok`
- [ ] **Step 3: Run** with and without `TEST_DATABASE_URL` (as in Task 3) → FAIL.
- [ ] **Step 4: Implement:**
  - **`db.go`:** `tlsConfig`, `poolConfig`, `iamToken`. Leave `pgxpool` lifetimes at their defaults, so connections are reopened, with new tokens, at least hourly.
  - **`items.go`:**
    - Handlers on `GET /api/items` and `POST /api/items`, with the Global Constraints status codes.
    - The body goes through `http.MaxBytesReader` (4096), and a `*http.MaxBytesError` maps to 413.
    - The name is checked with `strings.TrimSpace` and `utf8.RuneCountInString`.
    - Lists come from `SELECT … FROM app.items ORDER BY created_at DESC, id DESC LIMIT 100`. Every response is `application/json`.
  - **Status:** computed per request. A nil pool gives `off`; `pool.Exec(ctx, "SELECT 1")` under a 2 s timeout gives `ok`, and any error gives `failing`.
  - **`main.go`:**
    - **`setup-db`:** read the four env values, connect once with `pgx.ConnectConfig`, using user and password from env and `tlsConfig`, database `POSTGRES_DB`. Run `setupDB`, log the result, exit 0 or 1 (the Job's backoff retries).
    - **Serve:**
      1. If `POSTGRES_ENDPOINT` is set, load AWS config (`config.LoadDefaultConfig` with `AWS_REGION`) and build the pool with `iamToken`.
      2. `pool.Ping` with backoff from 1 s doubling to a 30 s cap, logging each failure (error text only), until it succeeds or SIGTERM arrives.
      3. Then `migrate`: an error is logged and the process exits with status 1; on success, log the `applied` count.
      4. Then listen on `:8080`.

      Nothing ever logs a token, a password or a connection string with credentials.
  - **Dockerfile:** copy `go.sum`, all `*.go` except tests, `migrations/` and `certs/` into the build stage. The final stage is unchanged.
  - **Dependencies:** `github.com/aws/aws-sdk-go-v2/config` and `github.com/aws/aws-sdk-go-v2/feature/rds/auth`, pinned.
- [ ] **Step 5: Run** the tests with and without `TEST_DATABASE_URL` → PASS. Then `mise exec -- make lint` → PASS.
- [ ] **Step 6: Container smoke test** (local, nothing pushed):
  - `docker buildx build --platform linux/amd64,linux/arm64` succeeds.
  - The amd64 image run with no env serves `/healthz` 200, and `/api/status` shows postgres `off`.
  - `docker run … /backend setup-db` with an unreachable `POSTGRES_ENDPOINT` exits 1 within a few seconds, without printing the password.
- [ ] **Step 7: Commit** `feat(backend): IAM database login over verified TLS, items API, live Postgres status, setup-db mode` (name the SDK versions and the bundle sha256).

### Task 5: Frontend: items list and add-item form

**Files:**
- Modify: `services/frontend/index.html`

**Interfaces:**
- **Consumes:** Task 4's API contract (Global Constraints).

- [ ] **Step 1: Implement** in plain HTML and inline JavaScript, with no framework and no build step:
  - The status panel as today; its values are now `ok`, `failing` or `off`.
  - A `<form>` with a labelled text input (`maxlength="200"`, `required`) and a submit button.
  - A `<ul>` of items, newest first, showing name and time.
  - On submit: `POST /api/items` with JSON; on 201, clear the input and reload the list; otherwise show the response's `error` (or the status) in an inline message with `role="status"`.
  - Names go in with `textContent` only. No `innerHTML` anywhere in the file.
  - Network calls keep the 5 s `AbortController` pattern.
- [ ] **Step 2: Local check**, using a throwaway stub backend that isn't committed (for example, a few lines of `python3 -m http.server` subclass under the scratchpad) that answers `/api/status`, `GET /api/items` and `POST /api/items`. Run the frontend image with `BACKEND_URL` pointing at the stub. Check with `curl` and, if you have one, a headless browser:
  - the list renders newest first
  - an item named `<b>bold</b>` shows its tags literally
  - a POST answered with 400 shows the stub's error text inline
- [ ] **Step 3: Run** `mise exec -- make lint` → PASS. `grep -c innerHTML services/frontend/index.html` → 0.
- [ ] **Step 4: Commit** `feat(frontend): items list and add-item form`.

### Task 6: `gitops/`: master secret, setup Job, backend wiring, policies

**Files:**
- Create: `gitops/apps/backend/base/{serviceaccount,externalsecret,job-setup-db}.yaml`
- Modify:
  - `gitops/apps/backend/base/{kustomization,deployment,networkpolicy}.yaml`
  - `gitops/infrastructure/system-configs/cluster-secret-store.yaml`
  - `scripts/lint-cluster-vars.env`
  - `docs/adr/0009-secrets-and-database-auth.md`
  - `docs/design.md` (Parked for later)

**Interfaces:**
- **Consumes:** Task 2's `cluster-vars` keys; Task 4's image contract (env names, `setup-db` argument, `/healthz`).

- [ ] **Step 1: Lint values.** Add to `lint-cluster-vars.env`:
  - `db_address=tpl-dev.cxxxxxxxxxxx.eu-central-1.rds.amazonaws.com`
  - `db_name=app`
  - `db_master_secret_arn=arn:aws:secretsmanager:eu-central-1:000000000000:secret:rds!db-00000000-0000-0000-0000-000000000000-AbCdEf`
- [ ] **Step 2: Manifests:**
  - **`serviceaccount.yaml`:** `backend` in `backend`, `automountServiceAccountToken: false`.
  - **`externalsecret.yaml`:**
    - `external-secrets.io/v1` ExternalSecret `db-master`, `refreshInterval: 1h`
    - `secretStoreRef` ClusterSecretStore `aws-secrets-manager`
    - target Secret `db-master`, `creationPolicy: Owner`
    - `data`: `username` and `password`, each `remoteRef.key: ${db_master_secret_arn}` with `property` of the same name
  - **`job-setup-db.yaml`:**
    - Job `setup-db`, annotation `kustomize.toolkit.fluxcd.io/force: enabled`, `backoffLimit: 6`, no `ttlSecondsAfterFinished`
    - pod label `app.kubernetes.io/name: setup-db`, `restartPolicy: Never`, `automountServiceAccountToken: false`, the Global Constraints security contexts
    - image `backend`, `args: ["setup-db"]`
    - env `POSTGRES_ENDPOINT=${db_address}`, `POSTGRES_DB=${db_name}`, and `POSTGRES_MASTER_USER`/`POSTGRES_MASTER_PASSWORD` from `secretKeyRef` `db-master` (`username`/`password`)
    - requests: cpu 50m, memory 64Mi; limit memory 128Mi
  - **`deployment.yaml`:**
    - `serviceAccountName: backend`
    - env `POSTGRES_ENDPOINT=${db_address}`, `POSTGRES_DB=${db_name}`, `POSTGRES_USER=app`, `AWS_REGION=${region}`
    - `startupProbe` on `/healthz`: `periodSeconds: 5`, `failureThreshold: 60`
    - memory limit 128Mi (request 64Mi)
    - no `secretKeyRef`, `envFrom` or Secret volume
  - **`networkpolicy.yaml`** adds two policies:
    - `allow-postgres`: pods with `app.kubernetes.io/name` In `[backend, setup-db]`, egress TCP 5432 to `ipBlock: ${vpc_cidr}`.
    - `allow-pod-identity`: pods `app.kubernetes.io/name: backend`, egress TCP 80 to `169.254.170.23/32`.
  - **`kustomization.yaml`:** list the three new files. The overlay's `images:` entry already retags both the Deployment and the Job.
  - **`cluster-secret-store.yaml`:** `spec.conditions: [{namespaces: [backend]}]`.
- [ ] **Step 3: Run** `mise exec -- make lint` → PASS. If the catalog lacks the ExternalSecret `v1` schema, skip it by name in `lint.sh`'s explicit list, with a comment, as slice 4 did.

  Then build the overlay and confirm the rendered output:
  - `kustomize build gitops/apps/backend/overlays/dev | grep -c 'image: \${ecr_backend_url}'` → 2
  - the Deployment holds no `secretKeyRef`

  Negative check, not committed: delete the `db_name` line from the lint env, and lint must FAIL on an unsubstituted `${db_name}`. Restore it.
- [ ] **Step 4: Docs.**
  - ADR-0009 gets a dated line: "Update 2026-12-28: the Job runs the backend image's `setup-db` mode, and also creates schema `app` owned by `app`, where the backend applies its own migrations ([ADR-0020](0020-backend-runs-its-own-migrations.md))."
  - design.md's Parked for later loses the two remaining "Slice 4b:" lines (Pod Identity egress, ClusterSecretStore `conditions`).
- [ ] **Step 5: Commit** `feat(gitops): RDS master secret, setup-db Job, backend service account, env and egress to Postgres and the Pod Identity agent; store limited to backend`.

### Task 7: Pull request

- [ ] **Step 1:** With the user's go-ahead, push `slice-4b-database` and open the PR using the `mattpocock-skills:pr` template. The body covers:
  - the goal
  - ADR-0009 (database half), 0012 (RDS tier), the new 0020
  - the user's choices: migrations A, Job placement A, no final snapshot
  - pinned versions
  - any trivy ignores, emulator overrides or kubeconform skips, with reasons
  - "real-apply results to follow"
- [ ] **Step 2:** `secrets`, `lint` and `emulator-test` are green, and the `emulator-test` log shows the Postgres tests ran, not skipped (`go test -v` output, or a count in the job summary). Fix and push (each push with the go-ahead) until they are.

### Task 8: Real apply before the merge (rebuilds the sandbox; every apply, push and live write needs the user's go-ahead)

Spec "Done when" 1–10. The agent stops at each **⏸**, reports, and continues only when the controller relays approval. A temporary pod in `backend` needs the restricted security context, and the label `app.kubernetes.io/name: setup-db` to reach Postgres.

- [ ] **Step 1: Preflight.** `aws sts get-caller-identity` works; there's no EKS cluster and no RDS instance in eu-central-1; the branch is pushed and CI is green.
- [ ] **Step 2: `infra` ⏸.** Saved plan (`TF_DATA_DIR=$PWD/.tfdata/dev-infra`, `plan -out`). Expected: only creates (the slice 4 set plus the RDS module), nothing to change or destroy. Apply. RDS adds about 10 minutes.
- [ ] **Step 3: SNS ⏸.** Ask the controller to have the user confirm the new subscription email. Continue without waiting; check it's confirmed before Step 10.
- [ ] **Step 4: Images ⏸.** `make images` pushes to ECR. Commit the tags as `chore(gitops): image tags <tag>` and push the branch ⏸.
- [ ] **Step 5: `platform` ⏸.** `TF_VAR_flux_branch=slice-4b-database`, saved plan. Expected: only creates, including both roles, both associations, the ESO policy and `cluster-vars` with the three `db_*` keys. Re-plan if more than about 5 minutes pass before approval (15-minute cluster token). Apply.
- [ ] **Step 6: First deploy.** Watch until every Kustomization is Ready, Job `setup-db` is Complete and the backend pods are Ready. Record:
  - the time from the `platform` apply to backend Ready
  - the Job's failed attempts, if any (expected 0; the pod may wait on `CreateContainerConfigError` until ESO creates `db-master`)
  - the backend's login retries
  - the `applied` count (1)

  If the `backend` Kustomization times out once and then recovers on retry, record it. Stop on a Failed Job.
- [ ] **Step 7: Checks** ⏸ for every write:

  | Check | Expected |
  |---|---|
  | temp namespace `probe`, pod: `POST /api/items` through the NLB, then `GET /api/items`, then `/api/status` | 201; the new item first; postgres `ok` |
  | `kubectl -n frontend port-forward svc/frontend 8080:8080`; curl `/`, `POST /api/items`, `GET /api/items` | page 200; 201; listed |
  | `kubectl -n backend get deploy backend -o json` | no `secretKeyRef`, `envFrom` or Secret volume |
  | `kubectl -n backend logs deploy/backend` and the Job's logs | no password, no `X-Amz-Signature`, no `password=` |
  | backend pod env | `AWS_CONTAINER_CREDENTIALS_FULL_URI` present |
  | `aws iam simulate-principal-policy`, backend role, `rds-db:connect` on `…/app` and on `…/<master user>` | allowed; implicitDeny |
  | same for the ESO role, `secretsmanager:GetSecretValue` on the real master ARN and on a made-up `…:secret:rds!db-00000000-…` ARN | allowed; implicitDeny |
  | temp pod in `backend` (`postgres:<major>-alpine` by digest, UID 70, env from `db-master`, `sslmode=verify-full` with the bundle, or `require` if mounting it is awkward): schema owner of `app`; `has_schema_privilege('app','public','CREATE')`; `rolcreaterole`, `rolsuper` of `app`; `pg_has_role('app','rds_iam','member')`; `pg_stat_ssl` joined to `pg_stat_activity` for `usename='app'` | `app`; f; f, f; t; every row `ssl = t` |
  | temp namespace `eso-scope` with an ExternalSecret naming the store and the master ARN | not synced; the status names the store's conditions |
  | `kubectl -n backend rollout restart deploy/backend` | new pods log `applied 0`; the earlier items are still listed |
  | `kubectl -n backend delete job setup-db`, then `flux reconcile ks backend -n flux-system` | the Job is recreated and Completes |
  | cleanup: the `probe` and `eso-scope` namespaces, the temp pods, the port-forward | gone; the items stay (app data, not check scaffolding) |

- [ ] **Step 8:** `make plan` with `TF_VAR_flux_branch=slice-4b-database` shows no changes in either state.
- [ ] **Step 9: Token refresh.** At least 65 minutes after the last backend restart, `POST /api/items` through the NLB returns 201, so connections recycled at pgx's 1-hour lifetime logged in with fresh tokens.
- [ ] **Step 10: Record ⏸.**
  - New facts go into `docs/design.md`'s live-results notes: first-deploy timing, Job attempts, Pod Identity with `automountServiceAccountToken: false`, the emulator's RDS gaps, anything that surprised.
  - Commit (`docs: slice 4b live results`) and push.
  - The results go into the PR body with no account ID, ARN or endpoint.

### Task 9: After the merge (the user merges; every apply needs approval)

Spec "Done when" 11.

- [ ] **Step 1:** `git switch master && git pull`. Saved plan for `platform` with `TF_VAR_flux_branch` unset ⏸. Expected: only the FluxInstance's branch changes. Apply.
- [ ] **Step 2:** The `flux-system` GitRepository's ref is `master` and Ready; every Kustomization is Ready; `GET /api/items` through the NLB returns the earlier items (temp pod, cleaned up).
- [ ] **Step 3:** `make plan` shows no changes in either state. Add these results to the PR description.
