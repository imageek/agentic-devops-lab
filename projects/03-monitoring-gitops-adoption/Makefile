# Project 03: the Prometheus/Grafana stack, deployed by Argo CD to staging
# (kind-lab) and prod (kind-multi).
#
#   make lint test   no cluster needed (CI runs these)
#   make render ENV=staging|prod   print what Argo CD would deploy
#   make grafana-secret CONTEXT=kind-lab   once per cluster, before `up`
#   make up          deploy to staging (kind-lab) through Argo CD, and wait
#   make smoke       check the running staging stack
#   make down        remove the stack from staging
#
# `up` makes Argo CD on kind-lab follow the current branch, which must be
# pushed. Set GITOPS_REVISION to follow another one.
#
# Run every recipe line in bash with strict mode, same as the scripts.
SHELL := bash
.SHELLFLAGS := -euo pipefail -c

# ---------------------------------------------------------------- settings
# kind-lab and kind-multi both run this Kubernetes version.
KUBERNETES_VERSION := 1.37.0
export KUBE_VERSION := $(KUBERNETES_VERSION)
# Run kubeconform from its pinned image, so it needn't be installed locally.
KUBECONFORM := docker run --rm -i ghcr.io/yannh/kubeconform:v0.8.0
# Schemas for custom resources (Argo CD's Application, the Prometheus
# operator's kinds), from the community CRDs-catalog, pinned to a commit.
CRDS_CATALOG := https://raw.githubusercontent.com/datreeio/CRDs-catalog/d2e317b7e8745be8edec578f8fab731be1a4a345

ENV ?= staging

# Targets are commands, not files, so always run them.
.PHONY: lint test render grafana-secret up smoke down

# ---------------------------------------------------------------- checks
# Each linter is skipped when there's nothing for it to check yet.
# Helm templates aren't plain YAML, so yamllint leaves them to helm lint.
lint:
	@find . -name .charts -prune -o \( -name '*.sh' -o -name '*.bats' -o -name '*.bash' \) -exec shellcheck {} +
	@find . -name .charts -prune -o \( -name '*.yaml' -o -name '*.yml' \) -not -path '*/templates/*' -exec yamllint {} +
	@for env in staging prod; do helm lint charts/monitoring-apps --set env=$$env; done

# No cluster needed. The bats suite asserts on the content; kubeconform checks
# every rendered manifest against its schema. There's no
# -ignore-missing-schemas, so a kind with no schema fails instead of being
# skipped. The one exception: kubeconform's schema repo has no schema for
# CustomResourceDefinition itself (404 for every version), so CRDs are skipped
# by name. They come unchanged from the upstream chart, and the staging deploy
# validates them against a real API server. bats comes from the system
# (brew install bats-core).
test:
	@command -v bats >/dev/null || { echo "bats not found: brew install bats-core" >&2; exit 1; }
	@bats tests
	@for env in staging prod; do \
	  echo "kubeconform: $$env"; \
	  scripts/render.sh "$$env" | $(KUBECONFORM) -strict -summary -skip CustomResourceDefinition \
	    -kubernetes-version $(KUBERNETES_VERSION) \
	    -schema-location default \
	    -schema-location '$(CRDS_CATALOG)/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'; \
	done

render:
	@scripts/render.sh $(ENV)

# ---------------------------------------------------------------- lifecycle
# Grafana's admin password, kept out of Git. Run it yourself: it creates a
# Secret, which is not something to hand to an agent.
grafana-secret:
	@[[ -n "$(CONTEXT)" ]] || { echo "usage: make grafana-secret CONTEXT=kind-lab|kind-multi" >&2; exit 2; }
	@scripts/grafana-secret.sh $(CONTEXT)

up:
	@scripts/stack.sh up staging

# Needs the running stack, so it's separate from test.
smoke:
	@bats tests/smoke

# Removes the stack only. kind-lab, its Argo CD (shared with project 01) and
# the monitoring namespace with its grafana-admin Secret all stay.
down:
	@scripts/stack.sh down staging
