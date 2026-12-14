#!/usr/bin/env bats
# The guard rails in scripts/: which environments and clusters they accept.
# No cluster needed; every case here fails before touching one.

setup() {
  load test_helper
}

@test "stack.sh needs a command and an environment" {
  run -2 "$PROJECT_DIR/scripts/stack.sh" up
  run -2 "$PROJECT_DIR/scripts/stack.sh" deploy staging
  run -2 "$PROJECT_DIR/scripts/stack.sh" up dev
}

@test "stack.sh refuses prod until milestone 4 wires it up" {
  run -1 "$PROJECT_DIR/scripts/stack.sh" up prod
  [[ $output == *"prod is not wired up yet"* ]]
}

@test "stack.sh refuses a branch that isn't on GitHub" {
  GITOPS_REVISION=no-such-branch-$$ run -1 "$PROJECT_DIR/scripts/stack.sh" up staging
  [[ $output == *"isn't on GitHub"* ]]
}

@test "grafana-secret.sh only works on kind-lab and kind-multi" {
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh"
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh" kind-other
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh" docker-desktop
}
