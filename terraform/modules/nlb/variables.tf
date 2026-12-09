variable "name" {
  description = "Load balancer name, also the prefix of its resources."
  type        = string
}

variable "vpc_id" {
  description = "VPC the load balancer and its target group live in."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR; the only source allowed to reach the listener and the only egress destination."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets the load balancer is placed in."
  type        = list(string)
}

variable "deletion_protection" {
  description = "Enable deletion protection on the load balancer."
  type        = bool
  default     = false
}

variable "cluster_name" {
  description = "EKS cluster name; tagged on the target group so Auto Mode may register targets in it."
  type        = string
}
