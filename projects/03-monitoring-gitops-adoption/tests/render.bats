#!/usr/bin/env bats
# The pre-merge gate on the monitoring stack: render both environments exactly
# as Argo CD would (scripts/render.sh) and assert on the manifests. Merging to
# main deploys prod, so these checks stop a bad change before Argo CD syncs it.
#
# kubeconform (in `make test`) checks the schemas; these check the content.

setup_file() {
  load test_helper
  local env
  for env in staging prod; do
    "$PROJECT_DIR/scripts/render.sh" "$env" >"$BATS_FILE_TMPDIR/$env.yaml"
    yq_json <"$BATS_FILE_TMPDIR/$env.yaml" >"$BATS_FILE_TMPDIR/$env.json"
  done
}

setup() {
  load test_helper
  STAGING="$BATS_FILE_TMPDIR/staging.json"
  PROD="$BATS_FILE_TMPDIR/prod.json"
}

# ---------------------------------------------------------------- Applications

@test "the apps chart refuses an environment it has no values files for" {
  run -1 helm template x "$PROJECT_DIR/charts/monitoring-apps" --set env=dev
  [[ $output == *'env must be staging or prod, got "dev"'* ]]
}

@test "render.sh refuses an unknown environment" {
  run -64 "$PROJECT_DIR/scripts/render.sh" dev
}

@test "each environment's apps load common values, then their own" {
  assert_jq "$STAGING" '[kind("Application") | .spec.sources[0].helm.valueFiles[1] | endswith("/staging.yaml")] | all'
  assert_jq "$PROD" '[kind("Application") | .spec.sources[0].helm.valueFiles[1] | endswith("/prod.yaml")] | all'
}

@test "kube-prometheus-stack applies server-side (its CRDs are too big otherwise)" {
  assert_jq "$PROD" 'named("Application"; "kube-prometheus-stack") | .spec.syncPolicy.syncOptions | index("ServerSideApply=true") != null'
}

@test "rendering is repeatable, so Argo CD won't see drift on every sync" {
  # A chart that generates random values (a password, a cert) at render time
  # differs on every render, and Argo CD would sync it forever.
  local again="$BATS_TEST_TMPDIR/prod-again.yaml"
  "$PROJECT_DIR/scripts/render.sh" prod >"$again"
  diff -u "$BATS_FILE_TMPDIR/prod.yaml" "$again"
}

# ---------------------------------------------------------------- Grafana

@test "exactly one Grafana runs, from its own chart" {
  for f in "$STAGING" "$PROD"; do
    assert_jq "$f" '[kind("Deployment") | select(.metadata.name | test("grafana"))] | map(.metadata.name) == ["grafana"]'
  done
}

@test "Grafana's admin password comes from a Secret outside Git" {
  assert_jq "$PROD" '[named("Deployment"; "grafana") | .spec.template.spec.containers[] | select(.name == "grafana")
    | .env[] | select(.name == "GF_SECURITY_ADMIN_PASSWORD") | .valueFrom.secretKeyRef.name] == ["grafana-admin"]'
  # ... and the chart doesn't also render one, with a password in it.
  assert_jq "$PROD" '[kind("Secret") | (.data // {}) + (.stringData // {}) | keys[]] | index("admin-password") == null'
}

@test "Grafana's sidecars watch the labels kube-prometheus-stack puts on its ConfigMaps" {
  local f=$PROD
  assert_jq "$f" '[kind("ConfigMap") | select(.metadata.labels.grafana_dashboard == "1")] | length > 0'
  assert_jq "$f" '[kind("ConfigMap") | select(.metadata.labels.grafana_datasource == "1")] | length == 1'
  assert_jq "$f" '[named("Deployment"; "grafana") | .spec.template.spec.containers[] | select(.name | startswith("grafana-sc-"))
    | .env[] | select(.name == "LABEL") | .value] | sort == ["grafana_dashboard", "grafana_datasource"]'
}

@test "the Prometheus datasource points at a Service that exists" {
  local url host
  url=$(jq -r "$JQ_DEFS"' kind("ConfigMap") | select(.metadata.labels.grafana_datasource == "1") | .data[]' "$PROD" |
    docker run --rm -i "$YQ_IMAGE" '.datasources[] | select(.type == "prometheus") | .url')
  host=${url#http://}
  host=${host%%[.:/]*}
  assert_jq "$PROD" "[named(\"Service\"; \"$host\")] | length == 1"
}

# ---------------------------------------------------------------- exposure

@test "nothing is exposed outside the cluster (use port-forward)" {
  for f in "$STAGING" "$PROD"; do
    assert_jq "$f" '[kind("Service") | .spec.type // "ClusterIP"] | all(. == "ClusterIP")'
  done
}

# ---------------------------------------------------------------- persistence

@test "prod keeps Prometheus, Alertmanager and Grafana data on PVCs" {
  assert_jq "$PROD" 'kind("Prometheus") | .spec.storage.volumeClaimTemplate.spec.storageClassName == "standard"'
  assert_jq "$PROD" 'kind("Alertmanager") | .spec.storage.volumeClaimTemplate.spec.storageClassName == "standard"'
  assert_jq "$PROD" 'named("PersistentVolumeClaim"; "grafana") | .spec.storageClassName == "standard"'
}

@test "prod caps Prometheus disk use (local-path doesn't enforce PVC sizes)" {
  assert_jq "$PROD" 'kind("Prometheus") | .spec.retentionSize != null'
}

@test "prod Grafana stops the old pod first, so the new one can mount its PVC" {
  assert_jq "$PROD" 'named("Deployment"; "grafana") | .spec.strategy.type == "Recreate"'
}

@test "staging keeps no data" {
  assert_jq "$STAGING" '[kind("PersistentVolumeClaim")] | length == 0'
  assert_jq "$STAGING" '[kind("Prometheus", "Alertmanager") | .spec.storage] | all(. == null)'
}

# ---------------------------------------------------------------- teardown

@test "only staging apps delete their resources when the app is deleted" {
  # Argo CD's resources finalizer cascades a delete. In prod, removing an app
  # must never take its PVCs with it.
  assert_jq "$STAGING" '[kind("Application") | .metadata.finalizers] | all(. == ["resources-finalizer.argocd.argoproj.io"])'
  assert_jq "$PROD" '[kind("Application") | .metadata.finalizers] | all(. == null)'
}

# ---------------------------------------------------------------- alerts

@test "the kind clock false positive is off, but real clock skew still alerts" {
  # Found by the staging smoke test: kind nodes run no NTP daemon.
  local alerts='[kind("PrometheusRule") | .spec.groups[].rules[] | .alert // empty]'
  assert_jq "$PROD" "$alerts | index(\"NodeClockNotSynchronising\") == null"
  assert_jq "$PROD" "$alerts | index(\"NodeClockSkewDetected\") != null"
}
