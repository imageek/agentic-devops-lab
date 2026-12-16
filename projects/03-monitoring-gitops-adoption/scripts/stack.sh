#!/usr/bin/env bash
# Build, check or remove one environment. Terraform (terraform/envs/<env>)
# owns the kind cluster, Argo CD and the root app; Argo CD deploys the rest.
#
#   scripts/stack.sh apply|wait|up|down staging|prod
#
# apply: terraform init + apply. Asks before changing anything unless
#        AUTO_APPROVE=1 (CI).
# wait:  until every app is Synced and Healthy (WAIT_SECONDS, default 600).
#        A brand-new cluster stops at Grafana until its admin Secret exists:
#        make grafana-secret CONTEXT=<context> (another terminal is fine).
# up:    apply, then wait.
# down:  staging: terraform destroy (deletes the cluster). Prod: refused; its
#        data is the point, so tearing it down is a manual, deliberate step.
#
# Environments, fixed here so nothing else can be targeted:
#   staging  kind-mon-staging  follows GITOPS_REVISION (default: the current branch)
#   prod     kind-multi        follows main, and is applied only from an
#                              up-to-date main checkout
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly PROJECT_DIR
readonly REPO_URL=https://github.com/imageek/agentic-devops-lab.git
readonly ARGOCD_NAMESPACE=argocd
readonly APPS=(monitoring kube-prometheus-stack grafana)
WAIT_SECONDS=${WAIT_SECONDS:-600}

usage() {
  echo "usage: ${0##*/} apply|wait|up|down staging|prod" >&2
  exit 2
}

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

kc() { kubectl --context "$CONTEXT" "$@"; }
tf() { terraform -chdir="$TF_DIR" "$@"; }

# ---------------------------------------------------------------- settings

# set_env ENV: sets CONTEXT, TF_DIR, REVISION and TF_VARS for one environment.
set_env() {
  case $1 in
    staging)
      CONTEXT=kind-mon-staging
      REVISION=${GITOPS_REVISION:-$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD)}
      TF_VARS=(-var "revision=$REVISION")
      ;;
    prod)
      # Fixed in envs/prod/main.tf too; there's no variable to override it.
      CONTEXT=kind-multi REVISION=main TF_VARS=()
      ;;
    *) usage ;;
  esac
  TF_DIR=$PROJECT_DIR/terraform/envs/$1
  readonly CONTEXT REVISION TF_DIR TF_VARS
}

# Argo CD pulls from GitHub, so the revision must exist there, not just here.
check_revision_pushed() {
  git -C "$PROJECT_DIR" ls-remote --exit-code --heads "$REPO_URL" "$REVISION" >/dev/null ||
    die "branch '$REVISION' isn't on GitHub, so Argo CD can't sync it. Push it first, or set GITOPS_REVISION."
}

# Prod's Terraform must be the merged code: on main, nothing uncommitted,
# and the same commit as GitHub's main.
check_prod_checkout() {
  local branch local_sha remote_sha
  branch=$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD)
  [[ $branch == main ]] || die "prod is applied only from main (on '$branch')"
  [[ -z $(git -C "$PROJECT_DIR" status --porcelain) ]] || die "prod: the checkout has uncommitted changes"
  local_sha=$(git -C "$PROJECT_DIR" rev-parse HEAD)
  remote_sha=$(git -C "$PROJECT_DIR" ls-remote "$REPO_URL" refs/heads/main | cut -f1)
  [[ $local_sha == "$remote_sha" ]] || die "prod: local main isn't GitHub's main; git pull first"
}

# ---------------------------------------------------------------- steps

apply() {
  if [[ $ENV == prod ]]; then check_prod_checkout; fi
  check_revision_pushed
  # -lockfile=readonly: use exactly the committed provider versions. Changing
  # them is a deliberate `terraform init -upgrade`, reviewed in a PR.
  tf init -input=false -lockfile=readonly >/dev/null
  echo "terraform apply: env=$ENV revision=$REVISION"
  local approve=()
  if [[ ${AUTO_APPROVE:-} == 1 ]]; then approve=(-auto-approve); fi
  tf apply -input=false "${TF_VARS[@]}" "${approve[@]}"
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
  kc -n "$ARGOCD_NAMESPACE" get application monitoring >/dev/null 2>&1 ||
    die "no root application on $CONTEXT; run: make up ENV=$ENV"
  local app status hint deadline=$((SECONDS + WAIT_SECONDS)) next_note=0
  for app in "${APPS[@]}"; do
    while status=$(app_status "$app"); [[ $status != Synced/Healthy ]]; do
      if ((SECONDS >= deadline)); then
        echo "application $app is '${status:-missing}' after ${WAIT_SECONDS}s" >&2
        grafana_hint >&2
        return 1
      fi
      # Say what's being waited on, every 30s, so a long wait isn't silent.
      if ((SECONDS >= next_note)); then
        echo "waiting for $app: ${status:-not created yet}"
        hint=$(grafana_hint)
        if [[ $hint == *grafana-admin* ]]; then
          echo "  Grafana needs its admin Secret: make grafana-secret CONTEXT=$CONTEXT"
        fi
        next_note=$((SECONDS + 30))
      fi
      sleep 5
    done
    echo "$app: Synced/Healthy"
  done
}

down() {
  [[ $ENV == staging ]] ||
    die "prod teardown is manual and deliberate: terraform -chdir=$TF_DIR destroy"
  tf init -input=false -lockfile=readonly >/dev/null
  tf destroy -input=false "${TF_VARS[@]}"
}

# ---------------------------------------------------------------- commands

main() {
  [[ $# -eq 2 ]] || usage
  local cmd=$1
  ENV=$2
  set_env "$ENV"
  readonly ENV
  case $cmd in
    apply) apply ;;
    wait) wait_healthy ;;
    up) apply && wait_healthy ;;
    down) down ;;
    *) usage ;;
  esac
}

main "$@"
