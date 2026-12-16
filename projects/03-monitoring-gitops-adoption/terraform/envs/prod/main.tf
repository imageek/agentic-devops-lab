# Settings for Terraform itself: which version it needs and which providers to download
terraform {
  required_version = "~> 1.17" # any 1.x from 1.17 up; refuses 2.0

  required_providers {
    kind = {
      source  = "tehcyx/kind" # registry.terraform.io/tehcyx/kind
      version = "0.13.0"      # exact pin; we bump it on purpose, never by accident
    }
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
  }
}

# configures the provider. kind needs no settings: it talks to the local Docker
provider "kind" {}

provider "helm" {
  kubernetes = {
    host                   = module.bootstrap.endpoint
    cluster_ca_certificate = module.bootstrap.cluster_ca_certificate
    client_certificate     = module.bootstrap.client_certificate
    client_key             = module.bootstrap.client_key
  }
}

module "bootstrap" {
  source       = "../../modules/bootstrap" # a local path, but could also be a GIT URL or a registry module
  env          = "prod"
  revision     = "main"
  cluster_name = "multi"
  extra_port_mappings = [
    { container_port = 80, host_port = 80 },
    { container_port = 443, host_port = 443 },
  ]
}

output "context" {
  value = module.bootstrap.context # an output passed through from the module
}
