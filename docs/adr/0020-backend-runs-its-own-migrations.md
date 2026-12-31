# ADR-0020: The backend applies its own schema migrations at start-up

## Status
Accepted

## Date
2026-12-28

## Context
The backend logs in to RDS as the `app` role by IAM ([ADR-0009](0009-secrets-and-database-auth.md)). The master password stays with the setup Job, so something has to decide who creates and changes the `items` table once `app` is the only role the application uses.

## Decision
- **Migrations:** numbered SQL files (`NNN_<name>.sql`) are embedded in the backend binary. At start-up the backend applies the ones not yet recorded in `app.schema_migrations`, each in its own transaction with its version row.
- **Lock:** a Postgres advisory lock makes replicas that start together migrate one at a time.
- **Failure:** a pod whose migration fails exits, so the Deployment never serves a half-migrated schema.
- **Runner:** about 40 lines of Go, no library.
- **Rights:** `app` owns schema `app`, so it can change tables there and nothing outside it. The setup Job creates role `app`, grants it `rds_iam`, grants role `app` to the master user only for `CREATE SCHEMA … AUTHORIZATION app` and revokes it again in the same transaction (RDS sends every direct or indirect `rds_iam` member to IAM login, and `app` is one, so a lasting membership would lock the master out of its password), creates schema `app` owned by `app`, revokes CREATE on `public` from PUBLIC, and grants `app` CONNECT on the database. It does nothing else. `app` can still create temporary tables (PUBLIC's default TEMPORARY privilege). They are session-scoped and vanish at disconnect, so nothing persistent lives outside schema `app`. This is accepted.

## Alternatives Considered

### B: The setup Job creates the tables; `app` gets row rights only
- Pros: the application has the fewest rights.
- Cons: every schema change goes through the Job and the master password.
- Rejected.

### C: A separate migration Job built from the backend image
- Pros: the same rights as A.
- Cons: adds ordering machinery, a second Job or a separate Flux app, to run before the Deployment.
- Rejected.

## Consequences
- Schema changes ship with the code that needs them. There is nothing extra to deploy.
- A bad migration crash-loops the new pods while the old ones keep serving.
- Migrations must stay compatible with the previous release, because old pods keep serving against the new schema during a rollout. Do not rename or drop a column in the same release that stops using it: expand first, contract later.
- There are no down migrations. A project can move to a migration library later.
- Tests run against a real Postgres: `TEST_DATABASE_URL` points at a superuser, and CI runs a `postgres` service container.
