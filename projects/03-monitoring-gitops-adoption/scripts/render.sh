#!/usr/bin/env bash
# Render what Argo CD would deploy for one environment, with no cluster.
#
#   scripts/render.sh staging|prod
#
# Prints one multi-document YAML stream: the Applications from the
# monitoring-apps chart, then each Application's upstream chart rendered with
# the chart version and value files that Application names. The value files
# come from this working tree, where Argo CD would read them from Git.
#
# Charts are pulled once into .charts/ and reused.
# Needs helm, jq and docker (yq runs from a pinned image).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(git -C "$PROJECT_DIR" rev-parse --show-toplevel)"
CHART_CACHE="$PROJECT_DIR/.charts"
YQ_IMAGE=mikefarah/yq:4.54.3
# The Kubernetes version Helm renders for: kind-lab and kind-multi both run it.
KUBE_VERSION="${KUBE_VERSION:-1.37.0}"

usage() {
  echo "usage: $0 staging|prod" >&2
  exit 64
}

die() {
  echo "render.sh: $*" >&2
  exit 1
}

# YAML stream on stdin -> one JSON array on stdout.
yq_json() {
  docker run --rm -i "$YQ_IMAGE" -o=json ea '[.]'
}

render_apps() {
  helm template monitoring-apps "$PROJECT_DIR/charts/monitoring-apps" \
    --namespace argocd --set env="$1"
}

# fetch_chart REPO_URL CHART VERSION
#   Prints the path of the chart's .tgz, pulling it if it isn't cached.
fetch_chart() {
  local repo=$1 chart=$2 version=$3
  local tgz="$CHART_CACHE/$chart-$version.tgz"
  if [[ ! -f "$tgz" ]]; then
    mkdir -p "$CHART_CACHE"
    helm pull "$chart" --repo "$repo" --version "$version" --destination "$CHART_CACHE" >/dev/null
  fi
  [[ -f "$tgz" ]] || die "helm pull did not produce $tgz"
  echo "$tgz"
}

# render_app APP_JSON
#   Renders the chart source of one Application (JSON on $1).
render_app() {
  local app=$1 name namespace repo chart version release tgz
  local src='.spec.sources[] | select(.chart)'
  name=$(jq -r '.metadata.name' <<<"$app")
  namespace=$(jq -r '.spec.destination.namespace' <<<"$app")
  repo=$(jq -r "$src | .repoURL" <<<"$app")
  chart=$(jq -r "$src | .chart" <<<"$app")
  version=$(jq -r "$src | .targetRevision" <<<"$app")
  release=$(jq -r "$src | .helm.releaseName // \"$name\"" <<<"$app")

  # $values/ is the root of this repo, as checked out by Argo CD.
  local -a value_args=()
  local file path
  while IFS= read -r file; do
    path="$REPO_ROOT/${file#\$values/}"
    [[ -f "$path" ]] || die "app $name: value file not found: $file"
    value_args+=(--values "$path")
  done < <(jq -r "$src | .helm.valueFiles[]" <<<"$app")

  tgz=$(fetch_chart "$repo" "$chart" "$version")
  # Argo CD installs the chart's CRDs too, so validate them as well.
  helm template "$release" "$tgz" --namespace "$namespace" --include-crds \
    --kube-version "$KUBE_VERSION" "${value_args[@]}"
}

main() {
  [[ $# -eq 1 ]] || usage
  case $1 in staging | prod) ;; *) usage ;; esac

  local apps_yaml app
  apps_yaml=$(render_apps "$1")
  printf '%s\n' "$apps_yaml"
  while IFS= read -r app; do
    echo "---"
    render_app "$app"
  done < <(yq_json <<<"$apps_yaml" | jq -c '.[] | select(.kind == "Application")')
}

main "$@"
