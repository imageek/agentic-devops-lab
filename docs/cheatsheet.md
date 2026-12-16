# Cheatsheet

Commands for working in this repo and checking the clusters, from a plain terminal. Run them from the
repo root unless a heading says otherwise. Plain Markdown: it reads the same on GitHub and pasted into
Obsidian (`pbcopy < docs/cheatsheet.md` copies it). Use the outline (GitHub's list icon, Obsidian's
Outline pane) to jump between sections.

> [!NOTE]
> Every `kubectl`/`helm` command names its cluster. `kind-mon-staging` is **staging** (break it freely);
> `kind-multi` is **prod**. Swap the context to point a check at the other one. Project 03's `make`
> targets act on staging unless given `ENV=prod`. `kind-lab` is project 01's cluster.

## Daily git and PR loop

Start a change from an up-to-date main, on a branch (never commit to main):

```sh
git switch main && git pull --ff-only
git switch -c feat/03-short-name        # or fix/, docs/, chore/, test/
```

Commit in small pieces, with a conventional message (`feat:`, `fix:`, `docs:`, `chore:`, `test:`, `ci:`,
scoped by project number):

```sh
git status --short
git diff                                # unstaged changes
git add -p                              # pick hunks interactively
git diff --staged                       # what's about to be committed
git commit -m "fix(03): what changed and why"
```

Push and open a PR:

```sh
git push -u origin HEAD
gh pr create --fill                     # title/body from the commits; or drop --fill to be prompted
gh pr view --web                        # open it in the browser
gh pr checks --watch                    # follow CI until it finishes
```

After the PR is merged:

```sh
git switch main && git pull --ff-only
git branch -d feat/03-short-name        # -d refuses if it isn't merged: a good safety net
git fetch --prune                       # forget remote branches GitHub deleted
```

Look around:

```sh
git log --oneline -10
git log --oneline main..HEAD            # commits on this branch, not on main
gh pr list                              # open PRs
gh pr view 17                           # one PR, in the terminal
gh run list --limit 5                   # recent CI runs
gh run view --log-failed                # logs of the failed steps of the last run
```

## Lint and test

```sh
pre-commit run --all-files                          # repo-wide hooks (what CI runs first)
make -C projects/03-monitoring-gitops-adoption lint test
```

Run one bats file, or one test by name:

```sh
cd projects/03-monitoring-gitops-adoption
bats tests/render.bats
bats tests/render.bats --filter "one Grafana"
```

## Project 03: monitoring stack

From `projects/03-monitoring-gitops-adoption/`:

| Command | Does |
|---|---|
| `make up` | `terraform apply` staging (asks first), following the current pushed branch, then wait until Healthy |
| `make up GITOPS_REVISION=main` | Same, following another pushed branch |
| `make apply` / `make wait` | The two halves of `up` |
| `make grafana-secret CONTEXT=kind-mon-staging` | Once per cluster: Grafana's admin password, in a Secret outside Git |
| `make up ENV=prod` | Prod; only from a clean `main` that matches GitHub's |
| `make smoke` / `make smoke ENV=prod` | Check a running stack (apps, targets, alerts, dashboards) |
| `make down` | `terraform destroy` staging: the whole cluster (prod is refused) |
| `make render ENV=prod` | Print exactly what Argo CD would deploy to an environment |
| `make lint test` | Everything that needs no cluster |

> [!NOTE]
> Staging follows whatever branch the last `make up` named. After its PR merges, point staging back at
> main, or it breaks once the branch is deleted: `make up GITOPS_REVISION=main`.

## Argo CD

```sh
kubectl --context kind-mon-staging -n argocd get applications          # sync and health of every app
```

Which Git revision each app is on, and its status. Child apps have two sources; the Git one has
`ref: values`:

```sh
kubectl --context kind-mon-staging -n argocd get application kube-prometheus-stack -o json |
  jq '{revisions: .status.sync.revisions, sync: .status.sync.status, health: .status.health.status}'
```

What's not in sync, or not healthy, inside an app:

```sh
kubectl --context kind-mon-staging -n argocd get application kube-prometheus-stack -o json |
  jq -r '.status.resources[] | select(.status != "Synced" or (.health.status // "Healthy") != "Healthy")
    | "\(.kind)/\(.name) \(.status) \(.health.status // "")"'
```

The last sync's result and message (why a sync failed):

```sh
kubectl --context kind-mon-staging -n argocd get application grafana -o json |
  jq '.status.operationState | {phase, message, finishedAt}'
```

Make Argo CD look at Git now instead of waiting up to 3 minutes:

```sh
kubectl --context kind-mon-staging -n argocd annotate application grafana \
  argocd.argoproj.io/refresh=normal --overwrite
```

Controller logs for one app:

```sh
kubectl --context kind-mon-staging -n argocd logs sts/argocd-application-controller --since=10m |
  grep 'application=grafana'
```

The Argo CD UI (user `admin`). The second command prints the initial admin password:

```sh
kubectl --context kind-mon-staging -n argocd port-forward svc/argocd-server 8080:443   # https://localhost:8080
kubectl --context kind-mon-staging -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

## Prometheus

These go through the API server's service proxy: no port-forward needed. Set the path once per shell:

```sh
PROM=/api/v1/namespaces/monitoring/services/kube-prometheus-stack-prometheus:http-web/proxy
```

Targets that aren't up (no output means all up):

```sh
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/targets?state=active" |
  jq -r '.data.activeTargets[] | select(.health != "up") | "\(.labels.job): \(.lastError)"'
```

Target health per job:

```sh
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/targets?state=active" |
  jq -r '.data.activeTargets[] | "\(.labels.job) \(.health)"' | sort | uniq -c
```

Firing alerts (`Watchdog` always fires: it's the heartbeat):

```sh
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/alerts" |
  jq -r '.data.alerts[] | select(.state == "firing") | "\(.labels.alertname) \(.labels.severity)"'
```

Run a PromQL query (URL-encode anything beyond plain metric names):

```sh
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/query?query=up" |
  jq -r '.data.result[] | "\(.metric.job) \(.value[1])"'
```

Is an alert rule loaded, and what does it check?

```sh
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/rules?type=alert" |
  jq -r '.data.groups[].rules[] | select(.name == "NodeClockSkewDetected") | .query'
```

The Prometheus UI:

```sh
kubectl --context kind-mon-staging -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090
# http://localhost:9090
```

## Grafana

```sh
kubectl --context kind-mon-staging get --raw \
  /api/v1/namespaces/monitoring/services/grafana:service/proxy/api/health      # {"database": "ok", ...}
```

The UI (user `admin`; the second command prints the password):

```sh
kubectl --context kind-mon-staging -n monitoring port-forward svc/grafana 3000:80       # http://localhost:3000
kubectl --context kind-mon-staging -n monitoring get secret grafana-admin \
  -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

Did the sidecar pick up the dashboards? Compare what the ConfigMaps ship with what Grafana reports
(the stat refreshes every 60s):

```sh
kubectl --context kind-mon-staging get configmaps -A -l grafana_dashboard=1 -o json |
  jq '[.items[].data // {} | keys | length] | add'
kubectl --context kind-mon-staging get --raw "$PROM/api/v1/query?query=grafana_stat_totals_dashboard" |
  jq -r '.data.result[0].value[1]'
```

Sidecar logs (each container in the pod has its own):

```sh
kubectl --context kind-mon-staging -n monitoring logs deploy/grafana -c grafana-sc-dashboard --tail=20
kubectl --context kind-mon-staging -n monitoring logs deploy/grafana -c grafana --tail=20
```

## Pods that won't start

```sh
kubectl --context kind-mon-staging -n monitoring get pods
```

Why each container is waiting (for example `CreateContainerConfigError secret "grafana-admin" not
found`), without wading through `describe`:

```sh
kubectl --context kind-mon-staging -n monitoring get pods -o json | jq -r '.items[] | .metadata.name as $p
  | .status.containerStatuses[]? | select(.state.waiting)
  | "\($p) \(.name): \(.state.waiting.reason) \(.state.waiting.message // "")"'
```

Recent events, newest last:

```sh
kubectl --context kind-mon-staging -n monitoring get events --sort-by=.lastTimestamp | tail -20
```

The full picture for one pod, and the logs of a container that crashed:

```sh
kubectl --context kind-mon-staging -n monitoring describe pod <pod>
kubectl --context kind-mon-staging -n monitoring logs <pod> -c <container> --previous
```

PVCs (prod only) and whether they're bound:

```sh
kubectl --context kind-multi -n monitoring get pvc
```

## Changing the stack

Every change goes through Git: Argo CD reverts edits made with `kubectl` (self-heal).

| To change | Edit |
|---|---|
| A setting for every environment | `values/<app>/common.yaml` |
| A setting for one environment | `values/<app>/staging.yaml` or `prod.yaml` |
| A chart version | `charts/monitoring-apps/values.yaml` (`charts:`) |
| How the apps are deployed | `charts/monitoring-apps/templates/` |

Preview the effect before pushing: render main in a separate worktree, and diff it against your
working tree. Your files aren't touched. `>|` because `noclobber` refuses `>` on an existing file:

```sh
git worktree add /tmp/main-render main
/tmp/main-render/projects/03-monitoring-gitops-adoption/scripts/render.sh staging >| /tmp/before.yaml
projects/03-monitoring-gitops-adoption/scripts/render.sh staging >| /tmp/after.yaml
diff /tmp/before.yaml /tmp/after.yaml
git worktree remove /tmp/main-render
```

Then test it, push it, and watch staging pick it up (from `projects/03-monitoring-gitops-adoption/`):

```sh
make lint test
git commit -am "feat(03): ..." && git push
kubectl --context kind-mon-staging -n argocd annotate application kube-prometheus-stack \
  argocd.argoproj.io/refresh=normal --overwrite
make smoke
```

Upgrading a chart: find the new versions, then read the upgrade notes before bumping. The repos, once
per machine:

```sh
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana-community https://grafana-community.github.io/helm-charts
```

```sh
helm repo update
helm search repo -l prometheus-community/kube-prometheus-stack | head -5
helm search repo -l grafana-community/grafana | head -5
helm show readme grafana-community/grafana --version <new> | awk '/^## Upgrading/,0' | head -60
```

What can be set in a chart, and its defaults:

```sh
helm show values grafana-community/grafana --version 15.0.0 | less
```

## Terraform (project 03)

Run it only in a root module, `terraform/envs/staging` or `terraform/envs/prod`, never in `modules/`.
From the repo root, `-chdir` saves the `cd`:

```sh
tf=projects/03-monitoring-gitops-adoption/terraform/envs/staging
terraform -chdir=$tf init                        # after adding a provider or module
terraform -chdir=$tf plan                        # read it: "forces replacement" means destroy + create
terraform -chdir=$tf plan -var revision=<branch> # what `make up` passes for staging
terraform -chdir=$tf state list                  # what Terraform manages here
terraform -chdir=$tf output                      # e.g. the kubectl context
terraform fmt -recursive projects/03-monitoring-gitops-adoption/terraform
```

- A destroy you didn't expect: read the `# (because ...)` line under it. "Not in configuration" usually
  means something was renamed or moved: add a `moved {}` block.
- State and `<cluster>-config` hold the cluster's admin key: never paste or commit them (both gitignored).
- Bumping a provider: `terraform init -upgrade`, then
  `terraform providers lock -platform=darwin_arm64 -platform=linux_amd64`, in each env. Commit both lock
  files. `make` uses `-lockfile=readonly`, so it never changes them by itself.

## kind clusters

```sh
kind get clusters
kubectl config get-contexts
kubectl --context kind-mon-staging get nodes
kind delete cluster --name lab          # project 01's cluster (project 03's are Terraform's: make down)
```

## Shell gotchas on this Mac

- `cat` is aliased to `bat`: for flags like `cat -e`, use `command cat`.
- `cp` and `rm` ask before overwriting or deleting: use `command cp` / `command rm` in scripts.
- `noclobber` is on: `>` won't overwrite a file; use `>|`.
- No `timeout` command on macOS.
- zsh doesn't split variables into words: `$CMD args` where `CMD="kubectl --context kind-mon-staging"` fails.
  Use an array (`k=(kubectl --context kind-mon-staging); "${k[@]}" get pods`) or a function.
- zsh expands unquoted globs: quote patterns like `'*.yaml'` in `find` and `grep --include`.
