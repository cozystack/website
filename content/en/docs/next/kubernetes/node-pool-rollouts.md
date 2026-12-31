---
title: "Changing a Worker Node Pool"
linkTitle: "Node Pool Rollouts"
description: "Which KubernetesNodes fields replace every worker VM of a pool when changed, and how that rollout proceeds."
weight: 15
---

Some fields of a worker node pool of a [managed Kubernetes cluster]({{% ref "/docs/next/kubernetes" %}}), the `KubernetesNodes` resource, take effect on the running workers, while others can only be applied by replacing them. A change of the second kind starts a rollout: every worker VM of the pool is replaced by a new one, one at a time. This page lists which fields do that and how the rollout behaves, so that a change can be planned rather than discovered.

## Why a change replaces the workers

A pool's workers are Cluster API Machines created by a `MachineDeployment` from two templates:

- the machine template, a `KubevirtMachineTemplate` (or a `ProxmoxMachineTemplate` on `substrate: proxmox`), which describes the worker VM;
- the `TalosConfigTemplate`, which holds the Talos machine config every worker boots with.

Both templates are named after a hash of their content: `kubernetes-<cluster>-<pool>-<hash>`. A change to anything that ends up in either template produces a template with a new name, the `MachineDeployment` points at it, and Cluster API rolls every Machine of the pool onto the new template. The same happens when the pool's Kubernetes `version` changes, since it is part of the Machine spec as well.

## Fields that replace every worker

Changing any of these on an existing pool rolls all its workers.

**The worker VM** (machine template):

| Field | Note |
| --- | --- |
| `instanceType` | Ignored when `resources.cpu` and `resources.memory` are both set |
| `resources.cpu`, `resources.memory` | |
| `diskSize` | |
| `storageClass` | |
| `roles` | Written as `node-role.kubernetes.io/<role>` labels on the VM |
| `gpus` | Also changes the machine config (node label and kernel modules) |
| `podCpuLimit`, `podCpuRequest` | |
| `logSerialConsole` | |
| `network`, `routeTable` | cozyplane VPC only |
| `osImage`, and `talos.version`, `talos.schematicID`, `talos.imageFactoryURL` when `osImage` does not override them | Re-images the pool |
| `talos.imageFactoryCA` | Kubevirt substrate, HTTP image import only |
| `proxmox.templateTags`, `proxmox.full`, `proxmox.storage`, `proxmox.pool`, `proxmox.network.*` | `substrate: proxmox` only |

**The Talos machine config** (`TalosConfigTemplate`):

| Field | Note |
| --- | --- |
| `version` | The kubelet image; the Machine's Kubernetes version changes too |
| `kubelet.*` | Reservations and eviction thresholds |
| `instanceType`, `resources` | The default kubelet reservations are computed from the worker size |
| `kernelModules` | |
| `talos.installerRepository`, and the resolved Talos version and schematic | The installer image in the config |
| `talos.registryMirrors` | |
| `talos.sysctls` | |
| `proxmox.dnsServers` | `substrate: proxmox` only |

`substrate` cannot be changed at all: the render fails instead of moving the pool to another hypervisor. Create a new pool on the other substrate and scale the old one down.

Anything else that reaches the rendered templates has the same effect, including a platform setting the templates read, such as the management cluster's domain, and a platform upgrade that changes the template text.

## Fields that do not replace workers

These are applied to the existing objects and leave the running workers in place:

- `minReplicas`, `maxReplicas`: autoscaler bounds;
- `maxUnavailable`: the rollout strategy itself;
- `maxUnhealthy`, `nodeStartupTimeout`, `readyUnknownTimeout`, `readyFalseTimeout`: the pool's `MachineHealthCheck`;
- `maxNodeProvisionTime`: an autoscaler annotation on the `MachineDeployment`.

## How a rollout proceeds

The `MachineDeployment` uses the `RollingUpdate` strategy with:

- `maxSurge: 1`, fixed. At most one worker above the pool's current size exists during a rollout, whatever the pool's size. It is not configurable, because the extra worker runs on capacity the platform lends for the rollout.
- `maxUnavailable: 0` by default. A replacement worker has to come up before an old one is drained and deleted, so the pool never runs below its size. On a pool with `gpus`, the default is `1`: the replacement VM may need the very GPU the old worker holds, so the old one has to go first.

So, with the defaults, the rollout goes one worker at a time: a new Machine is created from the new templates, boots and joins the cluster, then one old worker is drained (respecting PodDisruptionBudgets) and deleted, and the cycle repeats until no old worker is left.

`maxUnavailable` in the pool's values overrides the default:

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: KubernetesNodes
metadata:
  name: mycluster-workers
  namespace: tenant-foo
spec:
  cluster: mycluster
  maxUnavailable: 1
```

Set it when the default cannot work:

- With `0`, a rollout needs room for one extra VM. A tenant at its resource quota, or a cluster without capacity for one more worker, stalls the rollout: the new Machine stays `Pending` until room is made or `maxUnavailable` is raised to `1`.
- A Proxmox pool whose VM template passes a GPU through needs `1`. The chart cannot see that GPU, so it keeps the default of `0`, and the rollout would wait for the GPU forever.

With `maxUnavailable: 1`, an old worker is drained as soon as its replacement Machine is created, not when it has joined, so the pool runs one worker short during each step, and a one-worker pool has no worker at all until the replacement is ready.

A new worker must become `Ready` within the pool's `nodeStartupTimeout`, otherwise the `MachineHealthCheck` deletes it and a fresh one starts over. Raise the timeout before a rollout that is expected to boot slowly, such as a switch to a new `osImage` that each worker imports over HTTP.

## Watching a rollout

An administrator can follow the rollout through the Cluster API objects in the tenant namespace:

```bash
kubectl -n tenant-foo get machinedeployment kubernetes-mycluster-workers
kubectl -n tenant-foo get machines -l cluster.x-k8s.io/deployment-name=kubernetes-mycluster-workers
```

Machines from the new templates appear one at a time, and the old ones are deleted as their replacements become ready. A Machine that stays `Pending` usually means there is no room for the surge worker; one that keeps being recreated usually means it does not become `Ready` within `nodeStartupTimeout`.

For a Kubernetes version upgrade, change the parent `Kubernetes` resource first and then each pool's `version`: a pool may lag the control plane's minor version but not lead it, and the pool's render fails when it would.
