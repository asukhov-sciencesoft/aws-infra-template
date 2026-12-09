output "namespace" {
  description = "Namespace Flux is installed in."
  value       = kubernetes_namespace_v1.flux_system.metadata[0].name
}
