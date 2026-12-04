variable "name" {
  description = "VPC name, also used as the prefix of its resources."
  type        = string
}

variable "cidr" {
  description = "VPC CIDR block."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.cidr, 0))
    error_message = "cidr must be a valid IPv4 CIDR block."
  }
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway (cheap, dev) instead of one per AZ."
  type        = bool
  default     = true
}
