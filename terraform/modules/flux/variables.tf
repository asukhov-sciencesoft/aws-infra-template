variable "git_url" {
  description = "SSH URL of the GitOps repository, ssh://git@github.com/<owner>/<repo>.git."
  type        = string
}

variable "branch" {
  description = "Branch Flux syncs from."
  type        = string
}

variable "path" {
  description = "Path in the repository Flux reconciles, for example gitops/clusters/dev."
  type        = string
}

variable "ssh_identity" {
  description = "Private deploy key (OpenSSH format) Flux uses to pull the repository."
  type        = string
  sensitive   = true
}

variable "ssh_identity_pub" {
  description = "Public half of the deploy key."
  type        = string
}

variable "cluster_vars" {
  description = "Values published as the cluster-vars ConfigMap for Flux postBuild substitution. Keys must not contain dashes."
  type        = map(string)

  validation {
    condition     = alltrue([for k in keys(var.cluster_vars) : can(regex("^[_A-Za-z][_A-Za-z0-9]*$", k))])
    error_message = "cluster_vars keys must match ^[_A-Za-z][_A-Za-z0-9]*$ (Flux substitution rejects dashes)."
  }
}

variable "flux_version" {
  description = "Flux distribution version installed by the FluxInstance."
  type        = string
  default     = "2.10.x"
}

variable "chart_version" {
  description = "Version of the flux-operator and flux-instance Helm charts."
  type        = string
  default     = "0.64.1"
}
