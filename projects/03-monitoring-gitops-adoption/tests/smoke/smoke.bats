#!/usr/bin/env bats
# Smoke test for a running stack (`make smoke [ENV=prod]`), after `make up`.
# Everything goes through the API server's service proxy, so there's no
# port-forward to manage and no Grafana login needed.
#
# SMOKE_CONTEXT: the cluster (default kind-mon-staging; make sets it from ENV).
# GITOPS_REVISION: the branch Argo CD should be on (default: the current one).
# SMOKE_TIMEOUT: seconds to wait for things that settle (default 300).
# Waits report progress as "# ..." lines while they run.
#
# Lives in tests/smoke/ because `bats tests` doesn't descend into subfolders,
# so `make test` stays cluster-free.

readonly CONTEXT=${SMOKE_CONTEXT:-kind-mon-staging}
readonly PROM=/api/v1/namespaces/monitoring/services/kube-prometheus-stack-prometheus:http-web/proxy
readonly GRAFANA=/api/v1/namespaces/monitoring/services/grafana:service/proxy

# Once, before any test: with no root app there's nothing to wait for, so
# fail now instead of letting every test time out.
setup_file() {
  kubectl --context "$CONTEXT" -n argocd get application monitoring >/dev/null || {
    echo "no root application on $CONTEXT: run make up first" >&2
    return 1
  }
}

setup() {
  load ../test_helper
  EXPECTED_REVISION=${GITOPS_REVISION:-$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD)}
  TIMEOUT_SECONDS=${SMOKE_TIMEOUT:-300}
}

raw() { kubectl --context "$CONTEXT" get --raw "$1"; }

# eventually DESCRIPTION COMMAND...: retry COMMAND every 5s until it succeeds
# or SMOKE_TIMEOUT runs out. Prints COMMAND's last output on failure, and a
# progress line every 30s while waiting (fd 3 goes straight to the terminal;
# bats otherwise prints nothing until a test ends).
eventually() {
  local what=$1 out start=$SECONDS next_note=$((SECONDS + 30))
  local deadline=$((SECONDS + TIMEOUT_SECONDS))
  shift
  until out=$("$@" 2>&1); do
    if ((SECONDS >= deadline)); then
      echo "$what: still failing after ${TIMEOUT_SECONDS}s"
      echo "$out"
      return 1
    fi
    if ((SECONDS >= next_note)); then
      echo "# waiting for $what ($((SECONDS - start))s of ${TIMEOUT_SECONDS}s): ${out%%$'\n'*}" >&3
      next_note=$((SECONDS + 30))
    fi
    sleep 5
  done
}

# Prints "<git revision> <sync>/<health>" for one Application. The revision
# is the Git one (the `ref: values` source for the child apps), as last
# compared by Argo CD, so "Synced" is known to refer to it. Multi-source
# apps still report an empty `source` object, so check `sources` first.
app_status() {
  kubectl --context "$CONTEXT" -n argocd get application "$1" -o json | jq -r '
    (.status.sync.comparedTo
     | if .sources then (.sources[] | select(.ref == "values")) else .source end
     | .targetRevision)
    + " " + .status.sync.status + "/" + .status.health.status'
}

app_ok() {
  local status
  status=$(app_status "$1")
  echo "$1: $status"
  [[ $status == "$EXPECTED_REVISION Synced/Healthy" ]]
}

# Prints the active targets that aren't up, as "job: lastError". Empty and
# successful when all are up; fails if there are no targets at all.
targets_down() {
  local targets
  targets=$(raw "$PROM/api/v1/targets?state=active")
  jq -e '.data.activeTargets | length > 0' <<<"$targets" >/dev/null || { echo "no active targets"; return 1; }
  ! jq -er '.data.activeTargets[] | select(.health != "up") | .labels.job + ": " + .lastError' <<<"$targets"
}

# ---------------------------------------------------------------- Argo CD

@test "every app is Synced/Healthy at the expected revision" {
  for app in monitoring kube-prometheus-stack grafana; do
    eventually "app $app" app_ok "$app"
  done
}

# ---------------------------------------------------------------- Prometheus

@test "every Prometheus target is up" {
  eventually "targets" targets_down
}

grafana_target_up() {
  raw "$PROM/api/v1/targets?state=active" |
    jq -e '[.data.activeTargets[] | select(.labels.job == "grafana" and .health == "up")] | length == 1'
}

@test "Prometheus scrapes Grafana, through Grafana's own chart's ServiceMonitor" {
  # Retried: on a fresh cluster Prometheus finds the target a little after
  # the apps turn Healthy (seen in CI). Until then "every target is up" above
  # passes without it, so this is what proves it's there.
  eventually "grafana target" grafana_target_up
}

@test "no alert is firing but Watchdog (the always-on heartbeat)" {
  # Catches the kind control-plane targets: if their monitors were back on,
  # their *Down alerts would fire here (after their 15m `for`, so this test
  # alone won't catch it on a fresh cluster; the targets test above will).
  local firing
  firing=$(raw "$PROM/api/v1/alerts" | jq -r '.data.alerts[] | select(.state == "firing") | .labels.alertname' | sort -u)
  assert_equal "$firing" "Watchdog"
}

# ---------------------------------------------------------------- Grafana

# promql QUERY: prints the value of a one-series PromQL query, or fails.
promql() {
  raw "$PROM/api/v1/query?query=$1" | jq -er '.data.result | if length == 1 then .[0].value[1] else error("got \(length) series") end'
}

# Dashboards the ConfigMaps ship, in every namespace: one per JSON key.
dashboards_shipped() {
  kubectl --context "$CONTEXT" get configmaps -A -l grafana_dashboard=1 -o json |
    jq '[.items[].data // {} | keys | length] | add'
}

dashboards_loaded_equal() {
  local want got
  want=$(dashboards_shipped)
  got=$(promql grafana_stat_totals_dashboard) || return 1
  echo "Grafana has $got dashboards, ConfigMaps ship $want"
  ((got == want))
}

@test "Grafana's database is ok" {
  raw "$GRAFANA/api/health" | jq -e '.database == "ok"'
}

@test "Grafana loaded every dashboard the ConfigMaps ship" {
  # Read from Prometheus, so it also shows Grafana's metrics arrive there.
  # The stat refreshes every 60s (values/grafana/common.yaml).
  [[ $(dashboards_shipped) -gt 0 ]]
  eventually "dashboards" dashboards_loaded_equal
}
