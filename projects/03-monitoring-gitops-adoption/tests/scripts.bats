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

# A copy of scripts/ in a scratch Git repo, so prod's checkout checks can be
# tried on any branch without the real checkout (or Terraform) involved.
# Prints the copy's stack.sh.
scratch_checkout() {
  local repo=$BATS_TEST_TMPDIR/repo
  mkdir -p "$repo"
  cp -R "$PROJECT_DIR/scripts" "$repo/"
  git -C "$repo" init -q -b "$1"
  git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  git -C "$repo" add scripts
  git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q -m scripts
  echo "$repo/scripts/stack.sh"
}

@test "stack.sh applies prod only from main" {
  local stack
  stack=$(scratch_checkout some-feature)
  run -1 "$stack" apply prod
  [[ $output == *"only from main"* ]]
}

@test "stack.sh refuses prod from a main with uncommitted changes" {
  local stack
  stack=$(scratch_checkout main)
  touch "${stack%/scripts/*}/stray-file"
  run -1 "$stack" up prod
  [[ $output == *"uncommitted changes"* ]]
}

@test "stack.sh refuses prod from a main that isn't GitHub's main" {
  local stack
  stack=$(scratch_checkout main)
  run -1 "$stack" apply prod
  [[ $output == *"isn't GitHub's main"* ]]
}

@test "stack.sh never destroys prod" {
  run -1 "$PROJECT_DIR/scripts/stack.sh" down prod
  [[ $output == *"prod teardown is manual"* ]]
}

@test "stack.sh refuses a branch that isn't on GitHub" {
  GITOPS_REVISION=no-such-branch-$$ run -1 "$PROJECT_DIR/scripts/stack.sh" up staging
  [[ $output == *"isn't on GitHub"* ]]
}

@test "grafana-secret.sh only works on the lab clusters" {
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh"
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh" kind-other
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh" docker-desktop
  run -2 "$PROJECT_DIR/scripts/grafana-secret.sh" kind-lab   # project 01's cluster
}
