# ADR-0013: Pod security baseline without a policy engine

## Status
Accepted

## Date
2026-11-26

## Context
The brief asks for security best practices. A policy engine (Kyverno, Gatekeeper) is one more component to run and upgrade. Kubernetes already ships Pod Security Admission, and Auto Mode can enforce NetworkPolicies.

## Decision
- **Namespaces:** `app`, `monitoring`, `external-secrets`, `flux-system`.
- **Pod Security Admission** at `restricted` on `app`.
- **Deny-by-default NetworkPolicies** in the app namespace, with explicit allows:
  - frontend → backend
  - backend → Postgres, Valkey and S3
  - DNS
  - the Pod Identity agent

  The Auto Mode network policy controller is switched on through its ConfigMap.
- **AWS access** only through **EKS Pod Identity**, with one IAM role per workload.
- Every app runs **at least 2 replicas with a PodDisruptionBudget**.
- The frontend runs **unprivileged nginx**.
- No Kyverno or Gatekeeper in v1.

## Alternatives Considered

### Kyverno or Gatekeeper
- Pros: custom rules, for example "images only from our ECR".
- Cons: another component to run, upgrade and debug.
- Deferred.

### IRSA instead of Pod Identity
- Pros: older and widely known.
- Cons: role trust tied to each cluster's OIDC provider, so roles break when the cluster is rebuilt.
- Rejected.

## Consequences
- **`monitoring` namespace:** the log collector reads pod logs through `hostPath`, which the `baseline` and `restricted` levels forbid, so this namespace runs at a looser Pod Security level ([ADR-0010](0010-victoriametrics-observability.md)).
- **Charts must comply:** every chart deployed to `app` must set a `restricted`-compatible security context.
- **Out of scope:** account-level services (CloudTrail, GuardDuty, Config, Security Hub) belong to the account baseline.

Update 2026-12-22: one namespace per service (`frontend`, `backend`) replaces `app`, by the user's choice. The allow list for slice 4 is NLB → frontend, frontend → backend, DNS; slice 4b adds backend → Postgres and the Pod Identity agent, slice 6 adds Valkey and S3.
