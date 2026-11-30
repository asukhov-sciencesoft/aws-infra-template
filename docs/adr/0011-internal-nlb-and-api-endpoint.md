# ADR-0011: Internal Terraform-owned NLB; IAM-guarded public API endpoint

## Status
Accepted

## Date
2026-11-26

## Context
- Dev is internal-only ([ADR-0002](0002-one-internal-dev-environment.md)). Teams usually reach client environments through Zscaler or a VPN, and that choice is deferred.
- Whatever gets chosen will point at a private entry point, which should stay stable when Kubernetes objects or the cluster are recreated.
- CI on GitHub-hosted runners must reach the EKS API to apply the `platform` state ([ADR-0005](0005-two-states-and-cluster-vars.md)), and people need `kubectl` before any VPN exists.

## Decision
- **The NLB:**
  - The `infra` state creates an **internal NLB** in the private subnets, with one plain **TCP :80** listener and an IP target group.
  - The frontend Service is `ClusterIP`. An Auto Mode **`TargetGroupBinding`** registers the frontend pods in that target group; its ARN arrives through `cluster-vars`.
  - nginx in the frontend forwards `/api` to the backend, so the whole app is one origin behind one listener.
- **Other UIs:** Grafana and the rest are reached with `kubectl port-forward`.
- **The EKS API endpoint** is **public and private**, and every call is IAM-authenticated. The variable `cluster_endpoint_public_access_cidrs` stays open for now and gets narrowed to the VPN's outgoing IPs once the access method is chosen.

## Alternatives Considered

### Public ALB with an ACM certificate and external-dns
- Rejected: dev must not be publicly exposed.

### NLB created by Kubernetes (a `LoadBalancer` Service)
- Pros: the least code.
- Cons:
  - recreating the Service changes the NLB's DNS name, breaking whatever VPN config points at it
  - a leftover NLB blocks VPC deletion
  - the AWS Emulator can't test it
- Rejected.

### `kubectl port-forward` only, no load balancer
- Rejected: we want the internal entry point in place from v1.

### Private-only API endpoint
- Pros: the API isn't reachable from the internet.
- Cons: CI would need runners inside the VPC, and people would need a VPN that doesn't exist yet.
- Deferred until the access decision.

## Consequences
- **Stable entry point:** the NLB's name and private IPs survive Service changes and cluster rebuilds, and Terraform deletes it cleanly.
- **No TLS or DNS yet:** a certificate needs a domain, and both wait for the access decision. Traffic inside the VPC is unencrypted HTTP in the meantime.
- **Verification:** the done criterion checks the NLB from a temporary pod inside the VPC.
- **To verify:** that Auto Mode's `TargetGroupBinding` accepts a target group created by Terraform.
