# ADR-0010: VictoriaMetrics and VictoriaLogs; alerts to one SNS topic

## Status
Accepted

## Date
2026-11-26

## Context
The brief requires logging and monitoring. The direction prefers open source, everything should be managed through GitOps, and the budget is small. Monitoring that runs inside the cluster it watches goes down together with that cluster.

## Decision
- **Installation:** Flux installs everything below as HelmReleases into the `monitoring` namespace.
- **Metrics:** the `victoria-metrics-k8s-stack` chart:
  - single-node VictoriaMetrics, vmagent, vmalert, Alertmanager and Grafana
  - the chart's default dashboards and alert rules
- **Logs:** `victoria-logs-single`, plus `victoria-logs-collector` (`vlagent` running on every node). Both store data on gp3 EBS volumes.
- **Retention in dev:** metrics 30 days, logs 7 days. No tracing in v1.
- **Dashboards:** one app dashboard (request rate, errors, latency), kept as code in `gitops/`.
- **Flux failures** alert through vmalert rules on Flux's metrics; there's no separate Flux notification setup.
- **Alert routing:**
  - Alertmanager publishes to **one SNS topic** with an email subscription.
  - **CloudWatch alarms** (NLB unhealthy targets, RDS health) and the **AWS Budget** alert the same topic, so they still fire when the cluster is down.
  - The stack's always-firing Watchdog alert goes nowhere. The done criterion's test alert is a temporary rule fired by hand.
- **Access:** Grafana is reached with `kubectl port-forward`, using the admin password its chart generates, until the access decision is made ([ADR-0011](0011-internal-nlb-and-api-endpoint.md)).

## Alternatives Considered

### kube-prometheus-stack with Loki storing logs in S3
- Pros: the most common open-source stack; Loki's logs survive in S3.
- Cons: two tool families and two query languages.
- Not chosen: VictoriaMetrics keeps metrics and logs in one family.

### AWS-native: CloudWatch Container Insights and CloudWatch Logs
- Pros: nothing to run in the cluster.
- Cons: cost grows per GB ingested; weaker dashboards; not managed through GitOps.
- Rejected.

### Amazon Managed Prometheus with Amazon Managed Grafana
- Pros: managed services.
- Cons: per-user and per-sample pricing; less of it is managed through GitOps.
- Rejected.

## Consequences
- **Log durability:** VictoriaLogs stores data only on local disk. Logs sit on one EBS volume in one AZ, and losing that volume loses them. That's acceptable in dev.
- **Footprint:** the stack needs about 2–4 GB of node memory.
- **Pod security:** `vlagent` reads pod logs from the node's disk, so the `monitoring` namespace can't run at Pod Security level `restricted` ([ADR-0013](0013-pod-security-baseline.md)).
- **To verify:**
  - that `vlagent` can read pod logs on Auto Mode nodes
  - that Alertmanager can publish to SNS using Pod Identity credentials
