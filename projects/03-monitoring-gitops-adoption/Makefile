# Project 03: the Prometheus/Grafana stack. Terraform builds each cluster with
# Argo CD and the root app; Argo CD deploys the stack from Git.
#
#   make lint test                    no cluster needed (CI runs these)
#   make render ENV=staging|prod      print what Argo CD would deploy
#   make up [ENV=prod]                terraform apply, then wait until healthy
#   make grafana-secret CONTEXT=...   once per cluster (kind-mon-staging|kind-multi)
#   make smoke [ENV=prod]             check the running stack
#   make down                         terraform destroy staging (prod: refused)
#
# ENV defaults to staging (kind-mon-staging), which follows the current
# branch; it must be pushed. Set GITOPS_REVISION to follow another one.
# Prod (kind-multi) follows main and is applied only from an up-to-date main.
# AUTO_APPROVE=1 skips Terraform's "yes" prompt (CI).
#
# Run every recipe line in bash with strict mode, same as the scripts.
SHELL := bash
.SHELLFLAGS := -euo pipefail -c

# ---------------------------------------------------------------- settings
# Both clusters run this Kubernetes version (the kind node image in
# terraform/modules/bootstrap).
KUBERNETES_VERSION := 1.37.0
export KUBE_VERSION := $(KUBERNETES_VERSION)
# Run kubeconform from its pinned image, so it needn't be installed locally.
KUBECONFORM := docker run --rm -i ghcr.io/yannh/kubeconform:v0.8.0
# Schemas for custom resources (Argo CD's Application, the Prometheus
# operator's kinds), from the community CRDs-catalog, pinned to a commit.
CRDS_CATALOG := https://raw.githubusercontent.com/datreeio/CRDs-catalog/d2e317b7e8745be8edec578f8fab731be1a4a345

ENV ?= staging
CONTEXT_staging := kind-mon-staging
CONTEXT_prod := kind-multi
# Prod always follows main; staging follows GITOPS_REVISION or the branch.
REVISION_prod := main

# Targets are commands, not files, so always run them.
.PHONY: lint test render grafana-secret apply wait up smoke down

# ---------------------------------------------------------------- checks
# Each linter is skipped when there's nothing for it to check yet.
# Helm templates aren't plain YAML, so yamllint leaves them to helm lint.
lint:
	@find . -name .charts -prune -o \( -name '*.sh' -o -name '*.bats' -o -name '*.bash' \) -exec shellcheck {} +
	@find . -name .charts -prune -o \( -name '*.yaml' -o -name '*.yml' \) -not -path '*/templates/*' -exec yamllint {} +
	@for env in staging prod; do helm lint charts/monitoring-apps --set env=$$env; done
	@terraform fmt -check -recursive terraform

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
	@# Offline (-backend=false: state isn't read); downloads the locked providers.
	@for env in staging prod; do \
	  echo "terraform validate: $$env"; \
	  terraform -chdir=terraform/envs/$$env init -backend=false -input=false -lockfile=readonly >/dev/null; \
	  terraform -chdir=terraform/envs/$$env validate; \
	done

render:
	@scripts/render.sh $(ENV)

# ---------------------------------------------------------------- lifecycle
# Grafana's admin password, kept out of Git. Run it yourself: it creates a
# Secret, which is not something to hand to an agent.
grafana-secret:
	@[[ -n "$(CONTEXT)" ]] || { echo "usage: make grafana-secret CONTEXT=kind-mon-staging|kind-multi" >&2; exit 2; }
	@scripts/grafana-secret.sh $(CONTEXT)

# `up` is `apply` then `wait`. CI runs them separately, to create Grafana's
# Secret in between.
apply wait up:
	@scripts/stack.sh $@ $(ENV)

# Needs the running stack, so it's separate from test.
smoke:
	@SMOKE_CONTEXT=$(CONTEXT_$(ENV)) GITOPS_REVISION=$(or $(REVISION_$(ENV)),$(GITOPS_REVISION)) bats tests/smoke

# Staging: terraform destroy, which deletes the whole cluster. Prod: refused.
down:
	@scripts/stack.sh down $(ENV)
