# ADR-0001: Deliver a working repo of reusable modules; defer the generator

## Status
Accepted

## Date
2026-11-26

## Context
The brief asks for an infrastructure template for an abstract small project (frontend, backend, database) on AWS. It suggests delivering it as a git repo, or as a Claude skill that interviews the user (git hosting, CI/CD, expected RPS, storage) and generates the repos.

A generator is only as good as the code it produces, and none of that code exists or has been proven yet.

## Decision
v1 is **one working, deployable repo**. The reusable units are the Terraform modules in `terraform/modules/` and the Flux bases in `gitops/`. Future projects start by copying the repo.

The generator is deferred. When it comes, the preferred shape is:
- a `copier` template that holds every line of generated code, rendered the same way every time
- a thin Claude skill that runs the interview, turns fuzzy answers (such as expected RPS) into template inputs, and walks the user through bootstrap

The repo ships minimal sample apps (an nginx frontend and a Go backend) so it proves itself end to end. They exercise:
- the CI → ECR → Flux → running pod flow
- reads and writes to Postgres
- a status check for each optional dependency

## Alternatives Considered

### Claude skill that writes the code from scratch
- Pros: flexible; handles fuzzy requirements well.
- Cons: every run produces different code, so nothing can be tested ahead of time.
- Rejected: "production-ready" can't be guaranteed for code nobody has seen before.

### copier template now
- Pros: deterministic output; `copier update` offers an upgrade path.
- Cons: templating code that doesn't work yet doubles the work.
- Deferred until v1 works.

## Consequences
- Each project owns its copy; template fixes don't reach existing projects automatically.
- Every part of the template is exercised by the sample apps, so the definition of done in [design.md](../design.md) is testable.
- The template is tagged (`v0.x`) so projects can record which version they started from.
