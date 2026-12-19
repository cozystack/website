---
title: "GPU class catalog"
linkTitle: "GPU classes"
description: "Define the hoster's GPU offers and select them in virtual machines and Kubernetes worker pools."
weight: 45
---

{{% warning %}}
This page describes the accepted design for unreleased `next` documentation. Server integration is not released; these examples are not instructions for an installed Cozystack release.
{{% /warning %}}

A `GPUClass` is a cluster-scoped offer in the hoster's catalog. The hoster creates classes; tenants select them by name in a VMInstance or KubernetesNodes application. Class selection is an unreleased feature. It requires the GPU controller and VM admission integration; creating a class alone does not install a device plugin, configure a GPU profile or advertise capacity.

## Prepare the host

Configure the appropriate GPU path before adding an offer: [whole-GPU passthrough]({{% ref "/docs/next/virtualization/gpu" %}}) or [vGPU]({{% ref "/docs/next/virtualization/vgpu" %}}). The class's source must name the extended resource actually advertised by the device plugin and permitted by KubeVirt. Do not derive that string from the GPU's marketing name.

The examples below are synthetic. Replace their model, profile and resource names with values verified on your hardware and driver. They are not hardware recommendations. The two vGPU classes describe different licensing offers for the same advertised profile, not separate physical pools.

## Define an offer

Keep catalog manifests in the hoster's configuration repository and deploy them through the normal GitOps workflow. Do not put `status` in these manifests: the controller reports availability and conditions there.

### Whole GPU

```yaml
apiVersion: cozystack.io/v1alpha1
kind: GPUClass
metadata:
  name: example-whole-gpu
spec:
  displayName: "Example whole GPU"
  vendor: example
  model: example-model
  mode: passthrough
  source:
    devicePlugin:
      resourceName: example.com/whole-gpu
```

`metadata.name` is the tenant-facing catalog identifier: a DNS label of at most 63 characters. It is distinct from `spec.source.devicePlugin.resourceName`, which is the Kubernetes extended resource supplied by the device plugin. `devicePlugin` is the only supported source; a DRA backend is not configured by this API.

### Platform-licensed vGPU

```yaml
apiVersion: cozystack.io/v1alpha1
kind: GPUClass
metadata:
  name: example-licensed-vgpu
spec:
  displayName: "Example licensed vGPU"
  vendor: nvidia
  model: example-model
  mode: vgpu
  profile: example-profile
  maxCount: 1
  source:
    devicePlugin:
      resourceName: example.com/example-vgpu
  license:
    secretName: example-vgpu-license
    featureType: 1
```

`license.secretName` names the hoster's source Secret in `cozy-system`, with the key `client_configuration_token.tok`. Create that Secret through the hoster's secret-management process, not by copying a token into this example, an image or bootstrap values. `featureType` accepts `1` or `4` and defaults to `1`; choose it for the actual vGPU profile and guest driver. Guest image preparation is a separate prerequisite, defined by the accepted [guest licensing contract](https://github.com/cozystack/community/blob/00d8b5fd0e1cfe2cc63acc7021f040a3cb3c1b14/design-proposals/vgpu-vms/README.md#2-the-token-in-the-guest). The image must handle the `GPULICENSE` disk and prepare its licensing client before this offer can work; creating a catalog entry does not do that.

A vGPU class requires `profile`. A passthrough class permits neither `profile` nor `license`. The catalog describes an existing offer; it does not create the host's vGPU instances or set their profiles.

### Tenant-owned licensing

A vGPU offer without `license` is BYOL. The tenant supplies its own guest licensing, but still needs vGPU entitlement. For example:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: GPUClass
metadata:
  name: example-byol-vgpu
spec:
  vendor: nvidia
  model: example-model
  mode: vgpu
  profile: example-profile
  source:
    devicePlugin:
      resourceName: example.com/example-vgpu
```

The licensed and BYOL classes above share one `resourceName`. They describe the same cards but have separate class budgets. A hoster who does not want separate budgets on the same cards publishes one class per resource name. A BYOL guest image must not run the reference boot unit or script from the guest licensing contract.

### Optional settings and changes

| Field | Meaning |
| --- | --- |
| `displayName` | Human-readable offer name. |
| `memory` | Optional GPU memory per unit, as a positive Kubernetes quantity such as `16Gi`. It describes the offer; it does not partition GPU memory. |
| `maxCount` | Maximum units of this class per VM. When omitted, the effective limit is one for vGPU, or the GPUs available on one node for passthrough. An explicit limit must be at least one. |
| `tolerations` | Tolerations with `key`, `operator`, `value` and `effect`, copied onto class-based virt-launcher pods. Supported operators are `Exists` and `Equal`; the default operator is `Equal`. There is no `tolerationSeconds` field. |

`vendor`, `model`, `mode`, `profile` and `memory` identify the offer and are immutable. Create a new class when changing that identity. Changing the source resource name does not reconfigure the device plugin or move an existing VM to another GPU; check the replacement resource and KubeVirt configuration before using it for new starts. License changes reach a guest through a new VMI, not an OS reboot inside the existing VMI.

Tolerations allow placement on tainted nodes; they do not reserve a GPU or replace other scheduling constraints. An `Exists` toleration has no value. A class tolerates a `NoExecute` taint indefinitely or not at all; the catalog does not provide a timed grace period.

## Select a class as a tenant

Use these as application values or the corresponding application `spec` fragment, alongside the application's other required settings. They are not complete VM or worker-pool manifests. The tenant-facing `className` is the catalog name, not the device-plugin resource name.

### VMInstance

```yaml
gpus:
  - className: example-whole-gpu
    count: 1
```

For a licensed VM, select `example-licensed-vgpu` instead; for tenant-owned licensing, select `example-byol-vgpu`. A VM may take vGPUs from only one class. Repeating that class or requesting a larger `count` still has to satisfy its per-VM limit. Use a guest image prepared for that licensing mode, with a compatible driver. This selection fragment does not install the driver or configure the guest's licensing client; platform-licensed images must satisfy the [guest preparation prerequisite](#platform-licensed-vgpu).

Omitting `count` requests one unit. Keep an explicit count positive. The sum of class counts may expand to at most 1024 GPU units per VMI; that is an input bound, not a promise of available hardware. The admission integration resolves the class to KubeVirt GPU entries; do not add raw GPU requests beside those entries.

### KubernetesNodes

Set `gpus` on the KubernetesNodes pool itself:

```yaml
gpus:
  - className: example-whole-gpu
    count: 1
```

The count is **per worker**, not for the whole pool. Each worker needs its requested GPUs on one host. Class entries in this application support passthrough only; do not select a vGPU class for this worker-pool path. GPU drivers and the tenant cluster's GPU addon remain separate configuration. See [managed Kubernetes]({{% ref "/docs/next/kubernetes" %}}) for the cluster and worker-pool setup.

### Raw resource-name compatibility

Existing applications can keep requesting the device-plugin resource directly:

```yaml
gpus:
  - name: example.com/whole-gpu
```

A `gpus` list contains either class entries or raw `name` entries, never both. An entry selects exactly one of `className` and `name`; `count` belongs to class entries only. Raw entries do not opt into class-based license delivery, and the vGPU entitlement does not check them: raw vGPU names stay as open as before until a raw quota key on that resource name limits them.

## Usage and billing

The accepted usage contract records the class a VM was admitted with. Admission takes a snapshot of each class entry: the class name and UID, count, and resource name at that start. The launcher pod carries a verified copy, and its `Workload` reports the snapshot counts under `<class>.gpuclass.cozystack.io/devices` instead of the device-plugin resource name. Workers are recorded through their launcher pods in the same way. Cozystack records use; prices and charging belong to the hoster's external billing system.

A pod without a valid matching snapshot stays under the raw resource name. This includes raw-name pods and pods created before the class-usage change. GPU units are never counted under both the class key and the raw resource key. A resource-name change on a class reaches new VM starts only; it does not change a running VM's admitted class or counts.

Usage records also carry the admitted class UID. Budgets and usage keys use the class name, so deleting and recreating a class under the same name preserves those keys. Billing compares the UID in the record with the UID of the class it rates when it needs to distinguish the two objects. The exact UID field syntax remains pending server implementation. A billing client needs that API documented before it can rely on it.

The snapshot cannot be supplied or edited by a tenant. The create webhooks match objects carrying the reference label or a snapshot and remove snapshots they did not derive. A launcher receives the snapshot only when its creator, VMI owner UID, devices and requests match the admitted record. An admission policy keeps snapshots immutable on VMI and pod updates. The generic `workload.cozystack.io/resources` annotation cannot set class usage keys.

## Check availability and start failures

Read the catalog and a class's status with an explicitly chosen Kubernetes context:

```bash
kubectl --context YOUR_CONTEXT get gpuclasses
kubectl --context YOUR_CONTEXT get gpuclass example-whole-gpu --output yaml
```

`status.free` reports free units across eligible nodes; `status.maxFreePerNode` reports the largest free count on one node. Nodes must be Ready, not cordoned, and free of untolerated `NoSchedule` or `NoExecute` taints. These counters are observations, not reservations: availability can change before scheduling, and free units spread across hosts cannot satisfy a VM that needs them together on one host.

Classes sharing a resource name show views of the same physical capacity and use. Do not add their capacity or used-unit metrics together to calculate physical totals; count the physical pool once per resource name. Separate class budgets do not reserve separate hardware.

Check conditions as well as counts:

- `ResourceNameNotPermitted`: the resource is missing from KubeVirt's permitted-device table. Configure the VM-facing GPU path and the table before retrying.
- `LicenseSecretMissing`: a licensed class has no usable source Secret or token key. Inspect Secret names and keys without printing token payloads.

A missing or deleting class, or an unpermitted resource, causes a class-based start to be refused. Capacity shortage instead leaves a VM waiting for scheduling. For vGPU, the root entitlement comes from platform `gpu.vgpu`; each child tenant also needs its own entitlement and an entitled parent. Entitlement and GPU quota are separate checks. If a required license copy has not arrived, the launcher waits for its Secret rather than intentionally booting unlicensed.

## Holding and a possible DRA backend

Step 1 does not hold a GPU while a VM is stopped. Holding through `GPUClaim` belongs to step 2 and is not part of this application interface. The future hold mechanism remains Cozystack's responsibility; KubeVirt VEP 344, which proposed VM-scoped persistent claims, was closed as not planned.

The accepted host-layer design carries NVIDIA/kubevirt-gpu-device-plugin#192 as a downstream patch for vGPU VF discovery. NVIDIA gives DRA priority for new features; that does not mean support for the device plugin has ended. Cozystack has no timetable or resolved migration path that removes its downstream maintenance cost.

DRA is a possible future backend, not a configured source in step 1. The December 2026 design review found no released NVIDIA DRA driver serving vGPU. Such a release would not by itself replace the patched plugin: deployment in Cozystack also has to be resolved. The operator-managed driver uses `GPUCluster`, which cannot coexist with the `ClusterPolicy` used by the current Cozystack variants. A new `GPUCluster`-based variant or a standalone driver remain open options. Neither has been selected, and compatibility of a standalone driver with the current `vgpu` host layer has not been established.

## Contract sources

This page describes the accepted [GPU design](https://github.com/cozystack/community/blob/00d8b5fd0e1cfe2cc63acc7021f040a3cb3c1b14/design-proposals/gpudevice/README.md), including [class-attributed usage (0019)](https://github.com/cozystack/community/blob/00d8b5fd0e1cfe2cc63acc7021f040a3cb3c1b14/design-proposals/gpudevice/decisions/0019-gpu-usage-names-the-admitted-class.md), [duration-free tolerations (0020)](https://github.com/cozystack/community/blob/00d8b5fd0e1cfe2cc63acc7021f040a3cb3c1b14/design-proposals/gpudevice/decisions/0020-a-gpuclass-toleration-has-no-tolerationseconds.md) and [holding and DRA limits (0021)](https://github.com/cozystack/community/blob/00d8b5fd0e1cfe2cc63acc7021f040a3cb3c1b14/design-proposals/gpudevice/decisions/0021-holding-stays-with-gpuclaim-without-vm-scoped-claims.md).

The GPUClass API ([#4998](https://github.com/cozystack/cozystack/pull/4998)) and the per-class GPU budgets with the vGPU entitlement ([#5008](https://github.com/cozystack/cozystack/pull/5008)) are merged into cozystack/cozystack main but not released. The class controllers and application admission are still pending in [the stack starting at cozystack/cozystack#5013](https://github.com/cozystack/cozystack/pull/5013). Those changes need to land before the tenant examples and the class-usage integration can be used. This page does not claim that installed Cozystack releases already provide it.
