# Project 03: bring the Prometheus/Grafana stack on kind-multi under Argo CD.
#
#   make lint test   no cluster needed (CI runs these)
#   make up          TODO: install Argo CD + the monitoring apps on kind-lab
#   make down        TODO: remove them from kind-lab
#
# Run every recipe line in bash with strict mode.
SHELL := bash
.SHELLFLAGS := -euo pipefail -c

# Targets are commands, not files, so always run them.
.PHONY: lint test up down

# Each linter is skipped when there's nothing for it to check yet.
# Helm templates aren't plain YAML, so yamllint leaves them to helm lint.
lint:
	@find . \( -name '*.sh' -o -name '*.bats' -o -name '*.bash' \) -exec shellcheck {} +
	@find . \( -name '*.yaml' -o -name '*.yml' \) -not -path '*/templates/*' -exec yamllint {} +
	@find . -name Chart.yaml -exec dirname {} \; | while read -r chart; do helm lint "$$chart"; done

test:
	@echo TODO: render the monitoring apps and validate them with kubeconform

up:
	@echo TODO: deploy to kind-lab

down:
	@echo TODO: tear down from kind-lab
