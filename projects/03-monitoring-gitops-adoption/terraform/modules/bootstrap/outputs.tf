output "context" {
  description = "kubectl context of the cluster"
  value       = kind_cluster.this.context_name
}

output "endpoint" {
  description = "API server URL, e.g. https://127.0.0.1:58752."
  value       = kind_cluster.this.endpoint
}

output "cluster_ca_certificate" {
  description = "CA that signed the API server's certificate (PEM)."
  value       = kind_cluster.this.cluster_ca_certificate
}

output "client_certificate" {
  description = "Admin client certificate (PEM)."
  value       = kind_cluster.this.client_certificate
}

output "client_key" {
  description = "Admin client key (PEM). Still plain text in state."
  value       = kind_cluster.this.client_key
  sensitive   = true # hidden in plan/output text; the provider didn't mark it, so we do
}
