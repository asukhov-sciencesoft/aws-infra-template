#trivy:ignore:AWS-0040 ADR-0011: public API endpoint by design
#trivy:ignore:AWS-0041 ADR-0011: open CIDR default, narrowed per env via endpoint_public_access_cidrs
#trivy:ignore:AWS-0039 ADR-0004: secrets use the AWS-managed key, no customer KMS key
module "this" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.30.2"

  name               = var.name
  kubernetes_version = var.kubernetes_version
  vpc_id             = var.vpc_id
  subnet_ids         = var.subnet_ids

  compute_config = {
    enabled    = true
    node_pools = ["general-purpose", "system"]
  }
  upgrade_policy = {
    support_type = "STANDARD"
  }

  endpoint_public_access       = true
  endpoint_private_access      = true
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

  enabled_log_types                      = ["audit", "authenticator"]
  cloudwatch_log_group_retention_in_days = 14

  authentication_mode                      = "API"
  enable_cluster_creator_admin_permissions = false
  access_entries = {
    # keyed by ARN so reordering or removing one admin never replaces another's entry; toset drops duplicates
    for arn in toset(var.admin_principal_arns) : arn => {
      principal_arn = arn
      policy_associations = {
        cluster_admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  # ADR-0004: AWS-managed keys, so no KMS key and no envelope encryption config.
  create_kms_key    = false
  encryption_config = null
  # ADR-0006: Pod Identity only, no IRSA OIDC provider.
  enable_irsa = false
  # Auto Mode nodes use the cluster primary SG; the module's node SG (and its 0.0.0.0/0 egress) serves managed node groups only.
  create_node_security_group = false
  deletion_protection        = false
}
