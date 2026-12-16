variable "cluster_name" {
  description = "Name of the kind cluster. Its kubectl context is kind-<cluster_name>."
  type        = string # no default, so every caller must pass it
}

variable "node_image" {
  description = "kind node image, pinned by digest. default: the image kind v0.33.0 ships with"
  type        = string
  default     = "kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5"
}

variable "worker_count" {
  description = "Worker nodes besides the control plane. 0 runs everything on the control plane"
  type        = number
  default     = 0

  # Checked at plan time, before anything is touched
  validation {
    condition     = var.worker_count >= 0 && var.worker_count <= 3
    error_message = "worker count must be between 0 and 3"
  }
}

variable "argocd_chart_version" {
  description = "argo-cd helm chart version (argo-helm). Same pin as project 01"
  type        = string
  default     = "10.11.6"
}

variable "env" {
  description = "Which values the stack deploys with: staging or prod."
  type        = string

  validation {
    condition     = contains(["staging", "prod"], var.env)
    error_message = "env must be staging or prod."
  }
}

variable "revision" {
  description = "Git branch Argo CD follows. Must exist on GitHub."
  type        = string
}

variable "argocd_apps_chart_version" {
  description = "argocd-apps Helm chart version (argo-helm)."
  type        = string
  default     = "2.0.10"
}

variable "extra_port_mappings" {
  description = "Host ports mapped to the control-plane node, e.g. 80/443 for a Gateway. Fixed at cluster creation"
  type = list(object({
    container_port = number
    host_port      = number
  }))
  default = [] # staging maps nothing, so it never fights prod for host ports
}
