# 03-monitoring-gitops-adoption

## Goal
Run the Prometheus/Grafana monitoring stack the GitOps way: Argo CD deploys it from this repo to two
environments, with every change going through staging before prod.

| Environment | Cluster | Argo CD tracks | Use |
|---|---|---|---|
| staging | `kind-mon-staging` | the branch under test (`GITOPS_REVISION`) | try every change here first; throwaway |
| prod | `kind-multi` | `main` | the real monitoring stack; persistent |

## Architecture
Two layers, each with one owner:

- **Terraform** (`terraform/`) builds each environment's kind cluster, installs Argo CD with Helm, and
  creates the root Application. That's all it does.
- **Argo CD** deploys everything else from Git and keeps it there, fixing drift as it happens.

Terraform stops at bootstrap because it only sees drift when someone runs it, and the helm provider only
tracks a release's chart and values, not the live objects. Each cluster runs its own Argo CD (pull model),
so neither cluster needs credentials for the other.

Prometheus and Grafana come from **separate charts**, the usual setup in production:

- **`kube-prometheus-stack`** (prometheus-community) with its bundled Grafana turned off. It still ships
  its dashboards and datasource as ConfigMaps (`forceDeployDashboards`, `forceDeployDatasources`).
- **`grafana`** from `grafana-community/helm-charts`, where the chart moved from `grafana/helm-charts`.
  Its sidecar loads those ConfigMaps, so dashboards stay code with no clicking.

That way Grafana is upgraded, scaled and restarted on its own schedule, without touching Prometheus.

```mermaid
flowchart LR
  tf["terraform/envs/{staging,prod}"] -->|"kind cluster, Argo CD, root app"| argoS & argoP
  git["this repo: values/{common,staging,prod}"] --> argoS["Argo CD on kind-mon-staging"]
  git --> argoP["Argo CD on kind-multi"]
  argoS --> kpsS["kube-prometheus-stack"] & grafS["Grafana"]
  argoP --> kpsP["kube-prometheus-stack + PVCs"] & grafP["Grafana + PVC"]
```

### Layout
| Path | What |
|---|---|
| `terraform/modules/bootstrap/` | One environment: the `kind_cluster`, Argo CD (`helm_release`), and the root app through argo-helm's `argocd-apps` chart. |
| `terraform/envs/{staging,prod}/` | Root modules: provider pins, the lock file, and each env's inputs. Separate folders, so separate state. |
| `charts/monitoring-apps/` | App-of-apps: renders the two Argo CD Applications for one `env`. Pins the upstream chart versions. |
| `values/<app>/common.yaml` | Values for every environment. |
| `values/<app>/{staging,prod}.yaml` | Only what differs per environment (persistence, retention). |
| `scripts/render.sh` | Renders what Argo CD would deploy for an environment, reading the chart, version and value files from the Applications themselves. |
| `tests/render.bats` | Asserts on that render: one Grafana, no generated secrets, PVCs only in prod, a repeatable render, and more. |

Each Application has two sources (Argo CD *multi-source*): the upstream Helm chart, and this repo as
`$values` for the value files. So the chart version and the values both change through Git.

Settings worth knowing about:
- **Grafana admin credentials** come from a `grafana-admin` Secret created outside Git at bootstrap.
  The chart's default, a password generated at render time, would differ on every Argo CD sync.
- **kind control-plane metrics are off** (etcd, scheduler, controller-manager, kube-proxy): kind binds
  them to 127.0.0.1, so their targets would always be down and their alerts always firing.
- **No NodePorts:** the old kind-multi had no host port mappings, so they were never reachable. Use
  `kubectl port-forward`. Prod maps host ports 80/443 for a later Gateway.
- **Terraform state is a secret:** it holds the cluster's admin key (the kind provider doesn't even mark
  it sensitive), as does the `<cluster>-config` kubeconfig copy the provider writes next to it. Both are
  gitignored and stay local.

### Persistence (prod)
Prometheus, Alertmanager and Grafana get PVCs on kind's `local-path` StorageClass. Data survives pod
restarts and reschedules, but lives inside the kind node containers: `kind delete cluster` still erases it.

### Before this project
`kind-multi` had the stack installed by hand (`helm install`, no Argo CD, inspected 2026-12-14):
`kube-prometheus-stack-92.11.0` with its bundled Grafana, plus a second standalone `grafana-10.5.15`.
Services had been switched to NodePort outside Helm, and there was no persistence. It gets rebuilt from
scratch rather than adopted.

## Prerequisites
- Docker running, plus `terraform` (1.17), `kubectl`, `helm`, `jq`, `git` and `bats`
  (`brew install hashicorp/tap/terraform kubectl helm jq bats-core`). Terraform's kind provider creates
  clusters itself; the `kind` CLI is only handy for `kind get clusters`.
- Argo CD syncs from GitHub, so the branch you deploy must be pushed.

## Run
Staging (`kind-mon-staging`), following the current branch:

```sh
make up                       # terraform apply (it asks first), then wait until every app is Healthy
make up GITOPS_REVISION=main  # ...or follow any other pushed branch
```

On a brand-new cluster the wait stops at Grafana: create its admin password yourself, once per cluster.
It lives in a Secret, outside Git and outside Terraform's state. Another terminal is fine; the wait
picks it up:

```sh
make grafana-secret CONTEXT=kind-mon-staging
```

`make up` is `make apply` then `make wait`, and safe to re-run. It refuses a branch that isn't on GitHub,
since Argo CD reads from there. To drive Terraform by hand instead, run it in `terraform/envs/staging`
(never in `modules/`), with `-var revision=<branch>`.

Prod (`kind-multi`) is `make up ENV=prod`. It follows `main` (fixed in `envs/prod`, with no variable to
override it) and refuses to run unless the checkout is `main`, clean, and at GitHub's `main` commit, so
prod's Terraform is always merged code.

To open the UIs:

```sh
kubectl --context kind-mon-staging -n monitoring port-forward svc/grafana 3000:80
kubectl --context kind-mon-staging -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090
kubectl --context kind-mon-staging -n monitoring get secret grafana-admin \
  -o jsonpath='{.data.admin-password}' | base64 -d   # Grafana login: admin / this
```

## Test
```sh
make lint test            # no cluster needed; CI runs this
make render ENV=prod      # see exactly what Argo CD would apply to prod
```

`make lint` adds `terraform fmt -check`. `make test` runs the bats suite, validates every rendered
manifest with kubeconform (Kubernetes schemas, plus the CRDs-catalog for Argo CD and Prometheus operator
kinds), then runs `terraform validate` in both envs (offline, no state read). CustomResourceDefinitions
themselves are skipped by kubeconform: its schema repo has none for that kind. Needs helm, jq, bats,
terraform and Docker.

Against the running staging stack:

```sh
make smoke            # staging
make smoke ENV=prod
```

It fails at once if there's no root app, and prints what it's waiting for every 30s.

These checks go through the API server's service proxy, with no port-forward and no Grafana login:
- every app is Synced/Healthy at the branch Argo CD should follow
- every Prometheus target is up, Grafana's included
- no alert is firing except `Watchdog`
- Grafana holds every dashboard the ConfigMaps ship, a count read from Prometheus

The alert check found a kind-only false positive (`NodeClockNotSynchronising`), now disabled.

CI runs the same thing on every PR (job `e2e-03` in `.github/workflows/ci.yml`): `make apply` builds
staging with the same Terraform, following the PR's branch, then the Grafana Secret, `make wait` and
`make smoke`. It also counts each
app's Argo CD syncs and warns if any synced more than once on the fresh cluster. If a run fails, Argo CD's
state, events, controller logs and kind's logs are uploaded as the `diagnostics-e2e-03` artifact.

## Teardown
```sh
make down        # staging: terraform destroy, which deletes the kind-mon-staging cluster
```

Terraform asks before destroying. That removes everything, the Prometheus operator CRDs and the Grafana
Secret included, so the next `make up` needs `make grafana-secret` again.

Prod is refused on purpose: `make down ENV=prod` only prints the command. Its data is the point of it, so
tearing it down is something you type yourself (`terraform -chdir=terraform/envs/prod destroy`). Inside
prod, apps have no finalizer, so deleting one leaves its resources and PVCs in place, and the operator
CRDs are never pruned (deleting a CRD deletes every object of that kind).

## How this was built
- **Inspection first:** the agent looked at `kind-multi` read-only (Helm releases, values,
  Services, port mappings, StorageClass) before proposing anything. That turned up the duplicate
  Grafana, the out-of-Helm NodePort changes, and the moved Grafana chart.
- **Decisions I steered:** kind-lab as staging and kind-multi as prod; rebuild prod rather than
  adopt the hand-made install; Grafana from its own chart, as at my last job; persistence in prod.
- **Agent's choices:** multi-source Applications; a render script that reads the Applications
  so tests check what Argo CD really deploys; pinning Grafana chart 15.0.0 after reading its
  breaking changes.
- **Tests checked against a bad change:** re-enabling the bundled Grafana failed 3 tests, including
  the repeatable-render one, because of its generated password.
- **Milestone 2, staging:** the agent kept project 01's Argo CD as shared, installing it only when
  missing, so 03 can't overwrite 01's settings. Bash rather than Ansible for the bootstrap, since it's a
  few idempotent `helm`/`kubectl` calls.
- **Secrets stay with me:** my auto-mode rules block the agent from `kubectl ... secret`, so it wrote
  `make grafana-secret` for me to run instead of working around the rule.
- **Smoke tests found real problems:** Grafana's dashboard stat only refreshed every 30 minutes
  (now 60s), and `NodeClockNotSynchronising` fires forever on kind. Two SIGPIPE races under
  `pipefail` were fixed along the way; shellcheck (SC2337) caught one of them.
- **Milestone 3, CI:** `e2e-03` deploys every PR's branch through Argo CD on a throwaway cluster, so
  merging (which deploys prod) only happens after the same change ran in a staging-like cluster.
- **Milestone 4a, Terraform, written by me:** I asked to drive this part, as a Terraform learning
  exercise. The agent wrote it as lessons (one resource, then a module with `moved`, then Argo CD through
  the helm provider, then the root app, then prod) and checked each snippet against the providers in a
  scratch copy before handing it over; I wrote and applied the code. The agent did the scripts, Makefile
  and CI. Along the way: the kind provider writes an admin kubeconfig next to the state (now gitignored),
  a missing `client_certificate` only fails at apply time, and Terraform matches resources by address,
  not by what they are.
- **Agent's choices:** a folder per env rather than workspaces, so each has its own state; the root app
  through `argocd-apps` so one apply works on an empty cluster (`kubernetes_manifest` needs the API at
  plan time); `-lockfile=readonly` everywhere; prod guarded to merged `main`.
- **What running it turned up:** three kind clusters starved Docker Desktop's 6 CPUs (apiserver
  restarts, 8-minute image pulls), so the old kind-multi was deleted early and staging moved off the
  shared `kind-lab`.
- TODO: milestones 4b–5.
