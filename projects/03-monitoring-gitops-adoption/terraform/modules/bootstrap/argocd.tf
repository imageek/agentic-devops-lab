# Argo CD, installed once by Terraform. After this, Argo CD deploys everything else from Git.
resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = "argocd"
  create_namespace = true
  wait             = true # don't report success until pods are ready
  timeout          = 300  # in seconds

  # Same settings as stack.sh's `helm install --set ...`.
  # In helm provider 3.x, `set` is a list of objects (it was a repeated block in 2.x;
  # blog posts and AI suggestions often show the old syntax)
  set = [
    { name = "dex.enabled", value = "false" },
    { name = "notifications.enabled", value = "false" },
    { name = "applicationSet.replicas", value = "0" },
  ]
}
