# A module says which providers it uses, but leaves the exact version pin
# to the root module (envs/*), so every env pins in one place.
terraform {
  required_providers {
    kind = {
      source = "tehcyx/kind"
    }
    helm = {
      source = "hashicorp/helm"
    }
  }
}
