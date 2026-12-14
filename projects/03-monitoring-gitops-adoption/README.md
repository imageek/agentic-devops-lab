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
TODO

## Run
TODO

## Test
```sh
make lint test            # no cluster needed; CI runs this
make render ENV=prod      # see exactly what Argo CD would apply to prod
```

`make test` runs the bats suite, then validates every rendered manifest with kubeconform (Kubernetes
schemas, plus the CRDs-catalog for Argo CD and Prometheus operator kinds). CustomResourceDefinitions
themselves are skipped: kubeconform's schema repo has none for that kind. Needs helm, jq, bats and
Docker.

## Teardown
TODO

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
- TODO: milestones 2–5.
