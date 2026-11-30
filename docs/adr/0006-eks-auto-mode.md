# ADR-0006: EKS Auto Mode for nodes and core add-ons

## Status
Accepted

## Date
2026-11-26

## Context
For a small team, the recurring cost of running EKS is the upkeep: patching node images and upgrading core add-ons (Karpenter, the load balancer controller, the EBS storage driver, CoreDNS, the VPC CNI).

## Decision
- Use **EKS Auto Mode**.
- One custom **NodePool**: amd64 and arm64, Spot and on-demand, with a CPU limit set by the size tier ([ADR-0012](0012-switches-and-size-tiers-in-terraform.md)).
- The cluster's upgrade policy is **`STANDARD`**, so the cluster never slips into extended-support pricing.
- Control-plane **audit and authenticator logs** go to CloudWatch, kept for 14 days.
- People get cluster access through **EKS access entries** for a list of IAM role ARNs.
- Workloads reach AWS through **EKS Pod Identity**.
- The Auto Mode **network policy controller** is switched on with its ConfigMap ([ADR-0013](0013-pod-security-baseline.md)).

## Alternatives Considered

### Self-managed Karpenter on a small managed node group
- Pros: full control over versions and settings.
- Cons: we upgrade Karpenter and every core add-on ourselves.
- Rejected.

### Managed node groups with Cluster Autoscaler
- Pros: well known.
- Cons: slower scaling, and the same add-on upkeep.
- Rejected.

## Consequences
- **Cost:** Auto Mode charges a management fee of about 12% of the EC2 instance price, on top of the instance. That's roughly $10–20 a month at the S tier.
- **Pricing:** standard support costs $0.10 per cluster-hour; extended support costs $0.60.
- **Node replacement:** Auto Mode replaces nodes regularly (at least every 21 days, a figure still to verify). Every app therefore runs at least 2 replicas with a PodDisruptionBudget.
- **Annotations:** Auto Mode supports only a subset of the AWS Load Balancer Controller annotations. We always set the NLB scheme explicitly rather than relying on a default.
- **Images:** our images are built for amd64 and arm64 so Auto Mode can pick cheaper Graviton instances.
- **Unverified:** whether Auto Mode's locked-down nodes allow the log collector's access to the node's disk (see [ADR-0010](0010-victoriametrics-observability.md)).
