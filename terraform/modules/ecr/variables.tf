variable "name" {
  description = "Repository name."
  type        = string
}

variable "force_delete" {
  description = "Delete the repository even if it still holds images."
  type        = bool
  default     = false
}
