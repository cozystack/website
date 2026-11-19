---
title: "OpenCost"
linkTitle: "OpenCost"
description: "Enable the optional OpenCost package for per-namespace and per-workload cost allocation, and the packages it needs on a slim variant."
weight: 60
---

The `opencost` package deploys [OpenCost](https://github.com/opencost/opencost), which allocates cluster cost to
namespaces, workloads and pods from the usage data in VictoriaMetrics and the node prices.

The package is **opt-in**: an existing cluster is unchanged until it is enabled. It gives the cluster operator cost
data for the whole cluster; cost data per tenant through the Cozystack API or dashboard is not part of it.

## Enable the package

Add `cozystack.opencost` to `bundles.enabledPackages` in the [Platform Package]({{% ref "/docs/next/operations/configuration/platform-package" %}}):

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/bundles/enabledPackages/-", "value": "cozystack.opencost"}]'
```

## What OpenCost needs

OpenCost queries the VictoriaMetrics of the root tenant and allocates from the series `monitoring-agents` collects. It exits
at startup when that endpoint is missing. The package depends on `networking`, `victoria-metrics-operator`,
`monitoring-application` and `monitoring-agents`. The operator installs it only once everything it depends on is Ready, and
`enabledPackages` never pulls a dependency in. When one is missing or listed in `bundles.disabledPackages`, OpenCost stays not
installed, as with every other optional package.

- A full variant already installs these packages, so enabling `cozystack.opencost` is enough there.
- On a slim variant, list the packages that are opt-in there in `bundles.enabledPackages` as well:
  `cozystack.grafana-operator`, `cozystack.metrics-server`, `cozystack.monitoring-agents`, `cozystack.monitoring-application`,
  `cozystack.vertical-pod-autoscaler`, and, when OIDC is off, `cozystack.postgres-operator`.
- Set `monitoring.rootEnabled: true`. The slim variants default to `false`.

{{% alert title="Keep Tenant/root monitoring in sync" color="warning" %}}
`monitoring.rootEnabled` is only a value. The root tenant must also run monitoring (`spec.monitoring: true` on `Tenant/root`),
otherwise there is no VictoriaMetrics for OpenCost to query and it restarts until there is.
{{% /alert %}}

## Verify

```bash
kubectl get helmrelease --namespace cozy-opencost opencost
```
