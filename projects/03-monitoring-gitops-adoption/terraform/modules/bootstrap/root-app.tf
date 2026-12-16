# The root Application ("app of apps"). It renders charts/monitoring-apps from Git
# for one env, and that chart creates the kube-prometheus-stack and grafana apps.
# Installed through the argocd-apps chart because the helm provider can plan before
# the cluster exists (the kubernetes provider's kubernetes_manifest can't).

locals {
  repo_url  = "https://github.com/imageek/agentic-devops-lab.git"
  apps_path = "projects/03-monitoring-gitops-adoption/charts/monitoring-apps"

  root_app_values = {
    applications = { # argocd-apps 2.x: a map, keyed by Application name
      monitoring = {
        namespace = "argocd"
        # Staging only: deleting the root app deletes everything under it.
        # Prod never cascades, so removing an app can't take its data with it.
        finalizers = var.env == "staging" ? ["resources-finalizer.argocd.argoproj.io"] : []
        project    = "default"
        source = {
          repoURL        = local.repo_url
          targetRevision = var.revision
          path           = local.apps_path
          helm = {
            parameters = [
              { name = "env", value = var.env },
              { name = "revision", value = var.revision },
            ]
          }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
        }
      }
    }
  }
}

resource "helm_release" "root_app" {
  name       = "monitoring-root"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version
  namespace  = "argocd"

  values = [yamlencode(local.root_app_values)]

  # The application kind comes from argo-cd's CRDs and nothing above references
  # helm_release.argocd, so Terraform can't see the order by itself.
  depends_on = [helm_release.argocd]
}
