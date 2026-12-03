variable "name" {
  description = "Bucket name."
  type        = string
}

variable "force_destroy" {
  description = "Delete the bucket even if it still holds objects."
  type        = bool
  default     = false
}
