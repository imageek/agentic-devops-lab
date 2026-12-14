#!/usr/bin/env bash
# Deploy or remove the monitoring stack in one environment, through Argo CD.
#
#   scripts/stack.sh up|down staging|prod
#
# up:   create the cluster if it's missing (staging only), install Argo CD if
#       it's missing, apply the root application, and wait until every app is
#       Synced and Healthy. Safe to re-run.
# down: delete the root application. In staging, Argo CD then deletes the
#       stack. The Prometheus operator CRDs stay (Argo CD doesn't track them for
#       the cascade), as do the monitoring namespace and its grafana-admin
#       Secret, so `up` works again without a new password.
#
# Environments, fixed here so nothing else can be targeted:
#   staging  kind-lab    follows GITOPS_REVISION (default: the current branch)
#   prod     kind-multi  follows main
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly PROJECT_DIR
readonly REPO_URL=https://github.com/imageek/agentic-devops-lab.git
readonly APPS_PATH=projects/03-monitoring-gitops-adoption/charts/monitoring-apps
readonly ARGOCD_NAMESPACE=argocd
# Same pin as project 01, which shares kind-lab's Argo CD.
readonly ARGOCD_CHART_VERSION=10.11.6
readonly APPS=(monitoring kube-prometheus-stack grafana)
WAIT_SECONDS=${WAIT_SECONDS:-600}

usage() {
  echo "usage: ${0##*/} up|down staging|prod" >&2
  exit 2
}

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

kc() { kubectl --context "$CONTEXT" "$@"; }

# ---------------------------------------------------------------- settings

# set_env ENV: sets CONTEXT, CLUSTER and REVISION for one environment.
set_env() {
  case $1 in
    staging)
      CONTEXT=kind-lab CLUSTER=lab
      REVISION=${GITOPS_REVISION:-$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD)}
      ;;
    prod)
      # Prod is rebuilt in milestone 4; until then, refuse it.
      die "prod is not wired up yet"
      ;;
    *) usage ;;
  esac
  readonly CONTEXT CLUSTER REVISION
}

# Argo CD pulls from GitHub, so the revision must exist there, not just here.
check_revision_pushed() {
  git -C "$PROJECT_DIR" ls-remote --exit-code --heads "$REPO_URL" "$REVISION" >/dev/null ||
    die "branch '$REVISION' isn't on GitHub, so Argo CD can't sync it. Push it first, or set GITOPS_REVISION."
}

# ---------------------------------------------------------------- steps

ensure_cluster() {
  # Captured first, not piped into grep -q: under pipefail, grep exiting on the
  # first match can fail `kind` with SIGPIPE (shellcheck SC2337).
  local clusters
  clusters=$(kind get clusters 2>/dev/null || true)
  if grep -qx "$CLUSTER" <<<"$clusters"; then
    return
  fi
  echo "creating kind cluster $CLUSTER"
  local previous
  previous=$(kubectl config current-context 2>/dev/null || true)
  kind create cluster --name "$CLUSTER" --config "$PROJECT_DIR/kind-config.yaml" --wait 120s
  # kind switches the current context; put back whatever was selected.
  [[ -z "$previous" ]] || kubectl config use-context "$previous" >/dev/null
}

# Argo CD is shared by every project on the cluster: install it if it's
# missing, and otherwise leave its configuration alone.
ensure_argocd() {
  if helm --kube-context "$CONTEXT" status argocd -n "$ARGOCD_NAMESPACE" >/dev/null 2>&1; then
    echo "Argo CD already installed on $CONTEXT"
    return
  fi
  echo "installing Argo CD $ARGOCD_CHART_VERSION on $CONTEXT"
  helm --kube-context "$CONTEXT" upgrade --install argocd argo-cd \
    --repo https://argoproj.github.io/argo-helm --version "$ARGOCD_CHART_VERSION" \
    --namespace "$ARGOCD_NAMESPACE" --create-namespace --wait --timeout 5m \
    --set dex.enabled=false --set notifications.enabled=false --set applicationSet.replicas=0
}

# The root application: renders charts/monitoring-apps for this environment.
# In staging it carries Argo CD's resources finalizer, so deleting it deletes
# everything under it. Prod has none: removing an app there must never take
# its data with it.
apply_root_app() {
  local finalizers=""
  if [[ $ENV == staging ]]; then
    finalizers=$'\n  finalizers:\n    - resources-finalizer.argocd.argoproj.io'
  fi
  echo "applying root application: env=$ENV revision=$REVISION"
  kc apply -f - <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: monitoring
  namespace: $ARGOCD_NAMESPACE${finalizers}
spec:
  project: default
  source:
    repoURL: $REPO_URL
    targetRevision: $REVISION
    path: $APPS_PATH
    helm:
      parameters:
        - name: env
          value: $ENV
        - name: revision
          value: $REVISION
  destination:
    server: https://kubernetes.default.svc
    namespace: $ARGOCD_NAMESPACE
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
EOF
}

# Prints "<sync>/<health>" for one application, or nothing if it's missing.
app_status() {
  kc -n "$ARGOCD_NAMESPACE" get application "$1" \
    -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true
}

# Why Grafana isn't ready, if a container is stuck waiting (most often: the
# grafana-admin Secret hasn't been created).
grafana_hint() {
  kc -n monitoring get pods -l app.kubernetes.io/name=grafana \
    -o jsonpath='{range .items[*].status.containerStatuses[*]}{.name}: {.state.waiting.reason} {.state.waiting.message}{"\n"}{end}' \
    2>/dev/null | grep -v ': $' || true
}

wait_healthy() {
  local app status deadline=$((SECONDS + WAIT_SECONDS))
  for app in "${APPS[@]}"; do
    while status=$(app_status "$app"); [[ $status != Synced/Healthy ]]; do
      if ((SECONDS >= deadline)); then
        echo "application $app is '${status:-missing}' after ${WAIT_SECONDS}s" >&2
        grafana_hint >&2
        echo "If Grafana is waiting on grafana-admin: make grafana-secret CONTEXT=$CONTEXT" >&2
        return 1
      fi
      sleep 10
    done
    echo "$app: Synced/Healthy"
  done
}

# ---------------------------------------------------------------- commands

up() {
  check_revision_pushed
  ensure_cluster
  ensure_argocd
  apply_root_app
  wait_healthy
}

down() {
  echo "deleting root application on $CONTEXT"
  kc -n "$ARGOCD_NAMESPACE" delete application monitoring --ignore-not-found --wait --timeout 5m
}

main() {
  [[ $# -eq 2 ]] || usage
  ENV=$2
  set_env "$ENV"
  readonly ENV
  case $1 in
    up) up ;;
    down) down ;;
    *) usage ;;
  esac
}

main "$@"
