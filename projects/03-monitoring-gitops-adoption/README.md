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
make lint test
```

## Teardown
TODO

## How this was built
- TODO
