#!/usr/bin/env bash
# Create Grafana's admin credentials on one cluster, outside Git.
#
#   scripts/grafana-secret.sh kind-mon-staging|kind-multi
#
# Creates the monitoring namespace if needed, then the grafana-admin Secret
# (user admin, random 32-hex-character password) unless it already exists. The
# password is never printed and never appears on a command line; read it back
# with the command printed at the end.
set -euo pipefail

readonly NAMESPACE=monitoring
readonly SECRET=grafana-admin

usage() {
  echo "usage: ${0##*/} kind-mon-staging|kind-multi" >&2
  exit 2
}

# 32 hex characters (128 bits): no special character to trip up a shell or a
# URL later, and no pipe that could fail with SIGPIPE under pipefail.
random_password() {
  openssl rand -hex 16 | tr -d '\n'
}

main() {
  [[ $# -eq 1 ]] || usage
  case $1 in kind-mon-staging | kind-multi) ;; *) usage ;; esac
  local context=$1
  local -a kc=(kubectl --context "$context")

  "${kc[@]}" create namespace "$NAMESPACE" --dry-run=client -o yaml | "${kc[@]}" apply -f - >/dev/null

  if "${kc[@]}" -n "$NAMESPACE" get secret "$SECRET" >/dev/null 2>&1; then
    echo "$SECRET already exists on $context; leaving it alone"
    return
  fi

  # --from-file with a process substitution, so the password isn't in argv
  # (visible in ps) the way --from-literal would put it.
  "${kc[@]}" -n "$NAMESPACE" create secret generic "$SECRET" \
    --from-literal=admin-user=admin \
    --from-file=admin-password=<(random_password) >/dev/null
  echo "created $SECRET on $context. Read the password with:"
  echo "  kubectl --context $context -n $NAMESPACE get secret $SECRET -o jsonpath='{.data.admin-password}' | base64 -d"
}

main "$@"
