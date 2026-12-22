variable "arn" {
  description = "Load balancer ARN."
  type        = string
}

variable "target_group_arn" {
  description = "Target group ARN."
  type        = string
}

data "aws_lb" "this" {
  arn = var.arn
}

data "aws_lb_listener" "this" {
  load_balancer_arn = var.arn
  port              = 80
}

data "aws_lb_target_group" "this" {
  arn = var.target_group_arn
}

output "internal" {
  description = "Whether the LB is internal."
  value       = data.aws_lb.this.internal
}

output "load_balancer_type" {
  description = "LB type."
  value       = data.aws_lb.this.load_balancer_type
}

output "deletion_protection" {
  description = "Deletion protection flag."
  value       = data.aws_lb.this.enable_deletion_protection
}

output "cross_zone" {
  description = "Cross-zone load balancing flag."
  value       = data.aws_lb.this.enable_cross_zone_load_balancing
}

output "listener_protocol" {
  description = "Listener protocol."
  value       = data.aws_lb_listener.this.protocol
}

output "listener_target_group_arn" {
  description = "Target group the listener forwards to."
  value       = data.aws_lb_listener.this.default_action[0].target_group_arn
}

output "tg_protocol" {
  description = "Target group protocol."
  value       = data.aws_lb_target_group.this.protocol
}

output "tg_target_type" {
  description = "Target group target type."
  value       = data.aws_lb_target_group.this.target_type
}

output "tg_health_check_protocol" {
  description = "Target group health check protocol."
  value       = data.aws_lb_target_group.this.health_check[0].protocol
}

output "tg_health_check_interval" {
  description = "Target group health check interval."
  value       = data.aws_lb_target_group.this.health_check[0].interval
}

output "tg_health_check_healthy_threshold" {
  description = "Target group health check healthy threshold."
  value       = data.aws_lb_target_group.this.health_check[0].healthy_threshold
}

output "tg_deregistration_delay" {
  description = "Target group deregistration delay in seconds."
  value       = data.aws_lb_target_group.this.deregistration_delay
}

output "tg_tags" {
  description = "Target group tags."
  value       = data.aws_lb_target_group.this.tags
}
