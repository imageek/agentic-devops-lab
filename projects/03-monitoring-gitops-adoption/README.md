# 03-monitoring-gitops-adoption

## Goal
Run the Prometheus/Grafana monitoring stack the GitOps way: Argo CD deploys it from this repo to two
environments, with every change going through staging before prod.

| Environment | Cluster | Argo CD tracks | Use |
|---|---|---|---|
| staging | `kind-lab` | the branch under test (`GITOPS_REVISION`) | try every change here first; throwaway |
| prod | `kind-multi` | `main` | the real monitoring stack; persistent |

## Architecture
Each cluster runs its own Argo CD (pull model), so neither cluster needs credentials for the other.

Prometheus and Grafana come from **separate charts**, the usual setup in production:

- **`kube-prometheus-stack`** (prometheus-community) with its bundled Grafana turned off. It still ships
  its dashboards and datasource as ConfigMaps (`forceDeployDashboards`, `forceDeployDatasources`).
- **`grafana`** from `grafana-community/helm-charts`, where the chart moved from `grafana/helm-charts`.
  Its sidecar loads those ConfigMaps, so dashboards stay code with no clicking.

That way Grafana is upgraded, scaled and restarted on its own schedule, without touching Prometheus.

```mermaid
flowchart LR
  git["this repo: values/{common,staging,prod}"] --> argoS["Argo CD on kind-lab"]
  git --> argoP["Argo CD on kind-multi"]
  argoS --> kpsS["kube-prometheus-stack"] & grafS["Grafana"]
  argoP --> kpsP["kube-prometheus-stack + PVCs"] & grafP["Grafana + PVC"]
```

### Layout
| Path | What |
|---|---|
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
- **No NodePorts:** kind-multi had no host port mappings, so they were never reachable. Use
  `kubectl port-forward`.

### Persistence (prod)
Prometheus, Alertmanager and Grafana get PVCs on kind's `local-path` StorageClass. Data survives pod
restarts and reschedules, but lives inside the kind node containers: `kind delete cluster` still erases it.

### Before this project
`kind-multi` had the stack installed by hand (`helm install`, no Argo CD, inspected 2026-12-14):
`kube-prometheus-stack-92.11.0` with its bundled Grafana, plus a second standalone `grafana-10.5.15`.
Services had been switched to NodePort outside Helm, and there was no persistence. It gets rebuilt from
scratch rather than adopted.

## Prerequisites
- Docker Desktop running, plus `kind`, `kubectl`, `helm`, `jq`, `git` and `bats`
  (`brew install kind kubectl helm jq bats-core`).
- Argo CD syncs from GitHub, so the branch you deploy must be pushed.

## Run
Staging (kind-lab). Once per cluster, create Grafana's admin password yourself. It lives in a Secret,
outside Git:

```sh
make grafana-secret CONTEXT=kind-lab
make up                       # Argo CD on kind-lab follows the current branch
make up GITOPS_REVISION=main  # ...or any other pushed branch
```

`make up` creates `kind-lab` if it's missing, installs Argo CD only if it's missing (project 01 shares it),
applies the root application `monitoring`, and waits until every app is Synced/Healthy. It's safe to
re-run. If Grafana never gets healthy, it prints why, usually a missing `grafana-admin` Secret.

To open the UIs:

```sh
kubectl --context kind-lab -n monitoring port-forward svc/grafana 3000:80
kubectl --context kind-lab -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090
kubectl --context kind-lab -n monitoring get secret grafana-admin \
  -o jsonpath='{.data.admin-password}' | base64 -d   # Grafana login: admin / this
```

Prod (kind-multi) comes in milestone 4. Until then `scripts/stack.sh` refuses it.

## Test
```sh
make lint test            # no cluster needed; CI runs this
make render ENV=prod      # see exactly what Argo CD would apply to prod
```

`make test` runs the bats suite, then validates every rendered manifest with kubeconform (Kubernetes
schemas, plus the CRDs-catalog for Argo CD and Prometheus operator kinds). CustomResourceDefinitions
themselves are skipped: kubeconform's schema repo has none for that kind. Needs helm, jq, bats and
Docker.

Against the running staging stack:

```sh
make smoke
```

These checks go through the API server's service proxy, with no port-forward and no Grafana login:
- every app is Synced/Healthy at the branch Argo CD should follow
- every Prometheus target is up, Grafana's included
- no alert is firing except `Watchdog`
- Grafana holds every dashboard the ConfigMaps ship, a count read from Prometheus

The alert check found a kind-only false positive (`NodeClockNotSynchronising`), now disabled.

CI runs the same thing on every PR (job `e2e-03` in `.github/workflows/ci.yml`): a throwaway kind
cluster, the Grafana Secret, `make up` following the PR's branch, then `make smoke`. It also counts each
app's Argo CD syncs and warns if any synced more than once on the fresh cluster. If a run fails, Argo CD's
state, events, controller logs and kind's logs are uploaded as the `diagnostics-e2e-03` artifact.

## Teardown
```sh
make down
```
This deletes the root application. Staging apps carry Argo CD's resources finalizer, so Argo CD then
deletes everything they deployed, cluster-scoped RBAC and webhooks included (checked: nothing else
is left over). These stay:
- the `kind-lab` cluster
- its Argo CD, which project 01 uses too
- the `monitoring` namespace with its `grafana-admin` Secret, so `make up` works again right away
- the 10 Prometheus operator CRDs (`*.monitoring.coreos.com`). Argo CD applies them, but without its
  tracking annotation, so the cascade skips them. That matches `helm uninstall`, and it's the safer
  default: deleting a CRD deletes every object of that kind in the cluster. The next `make up` reuses
  and updates them. To remove them on kind-lab:
  ```sh
  kubectl --context kind-lab get crd -o name | grep monitoring.coreos.com |
    xargs kubectl --context kind-lab delete
  ```

To remove everything, use `kind delete cluster --name lab`. That removes project 01's apps as well.

Prod apps have no finalizer: deleting one there leaves its resources and PVCs in place.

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
- TODO: milestones 4–5.
