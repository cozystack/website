---
title: "Upgrading from v1.8 to v1.9"
linkTitle: "Upgrading to v1.9"
description: "What changes when a Cozystack v1.8 cluster is upgraded to v1.9, and what has to be done before and after the upgrade."
weight: 9
---

This page lists the changes Cozystack v1.9 makes to a cluster that runs v1.8, and the action each one needs. The upgrade itself follows the usual procedure in [Upgrading Cozystack]({{% ref "/docs/next/operations/cluster/upgrade" %}}). A cluster on v1.7 or earlier is upgraded to v1.8 first; see [Upgrading from v1.7 to v1.8]({{% ref "/docs/next/operations/cluster/upgrade-to-v1.8" %}}).

## Before you upgrade

- Prepare, but do not apply, new versions of the manifests, Terraform configurations and scripts that create VMInstance, Kubernetes or KubernetesNodes applications with a VPC or an extra network. The keys to rename are in [VPC and network value names](#vpc-and-network-value-names). The v1.8 charts ignore the new keys without an error: applied before the upgrade, they take a VM or a cluster out of its VPC, and a VM loses its address.
- Pause whatever applies those manifests, such as GitOps, for the time of the upgrade. Switch it to the new keys and resume it once the migration Job described below has finished.

## VPC and network value names

The values through which a virtual machine and a tenant Kubernetes cluster name their VPC or extra networks are renamed. A VM now describes its interfaces: `primaryInterface` is the interface every VM has, and each entry of `additionalInterfaces` is one more. A Kubernetes cluster and its node pools name their VPC under `vpc`.

| Application | Key in v1.8 | Key in v1.9 |
|---|---|---|
| VMInstance, Kube-OVN networking | `networks[].name` | `additionalInterfaces[].networkAttachment` |
| VMInstance, cozyplane networking | `networks[0].name` | `primaryInterface.vpc.name` |
| VMInstance | `subnets[]` | removed; rename as for `networks[]` |
| VMInstance | `routeTable` | `primaryInterface.vpc.routeTable` |
| Kubernetes, KubernetesNodes | `network.name` | `vpc.name` |
| KubernetesNodes | `routeTable` | `vpc.routeTable` |

The values themselves do not change. With Kube-OVN networking, `networkAttachment` takes the same NetworkAttachmentDefinition name that `networks[].name` took, which for a VPC subnet is its `subnet-<id>`:

**Before:**
```yaml
networks:
  - name: subnet-<id>
```

**After:**
```yaml
additionalInterfaces:
  - networkAttachment: subnet-<id>
```

With cozyplane networking, the single `networks` entry named the VPC of the VM's one interface, so it moves to `primaryInterface` together with `routeTable`:

**Before:**
```yaml
networks:
  - name: <vpc>
routeTable: <route table>
```

**After:**
```yaml
primaryInterface:
  vpc:
    name: <vpc>
    routeTable: <route table>
```

A platform migration rewrites the values stored in the cluster during the upgrade, so most existing applications need no action. The exceptions are listed below.

The [`default`]({{% ref "/docs/next/operations/configuration/variants#default" %}}) variant runs no platform migrations. On such a cluster, run `bash 73 finish` after the packages have moved to v1.9, as described under [Rolling back to v1.8](#rolling-back-to-v18), or rename the keys by hand then. Do not rename them before the upgrade.

The migration does its work after the new charts arrive, not before. A v1.8 chart given the new keys would ignore them and take a VM or a cluster out of its VPC, so the upgrade starts the `cozystack-vpc-values-migration-73` Job in `cozy-system`, and the Job rewrites an application's values once the v1.9 chart has refused them. For a short time after the upgrade the HelmRelease of each affected application is therefore not ready, with a message that says its values are no longer read. The running VM or cluster is not touched meanwhile.

The Job's log lists every application it moved. It leaves these for you:

- A suspended release: resume it, and the Job moves it while it is still running. Otherwise run `bash 73 finish`, as described under [Rolling back to v1.8](#rolling-back-to-v18).
- A release that sets an old key next to a new one: remove the one you do not mean.
- On cozyplane, a VM that lists `networks` but has no PortClaim: nothing says whether the first network is the VM's main interface. Name it in `primaryInterface` or in `additionalInterfaces` yourself.

```bash
kubectl logs -n cozy-system job/cozystack-vpc-values-migration-73
```

The v1.9 charts do not read the old keys. A release whose values still carry one is refused with an error that names the key to use instead, rather than applied with the old key ignored. This is what happens to a manifest, a Terraform configuration or a script kept outside the cluster that still uses the old names after the upgrade, so edit those by hand.

### Rolling back to v1.8

Do this while the v1.9 charts are still installed:

1. Stop whatever else writes these applications, such as GitOps or a controller that follows the published schema, and let running RestoreJobs finish. A new key written after step 3 reaches the v1.8 charts, which ignore it and delete the VM's PortClaim, and its address with it.
2. On cozyplane, look for network settings v1.8 does not have. The script below does not check for them:

   - Additional interfaces and extra addresses of a VM. Remove them, then restart the VM.
   - A fixed address or security groups of a VM, and any VM created on v1.9 in a VPC. Their PortClaim holds settings the v1.8 chart does not write, and a PortClaim cannot be changed, so the VM's release fails after the rollback. To fix it, delete the VM and create it again on v1.8. Its disks are separate applications and are kept, but the VM gets a new address.
   - Security groups of a Kubernetes cluster. The v1.9 chart does not let you remove them from an existing cluster, and the v1.8 charts ignore them, so after the rollback the cluster runs without them.

3. Write the values back in the v1.8 shape. The script needs `bash`, `kubectl` and `jq`, and a checkout of the v1.9 source tree:

   ```bash
   cd packages/core/platform/images/migrations/migrations
   KUBECTL_CONTEXT=<management cluster> bash 73 revert
   ```

   The v1.9 charts now refuse these applications. The running VMs and clusters are not touched.
4. Roll the platform back.
5. Resume only the writers that use the v1.8 keys.

Do not restore a backup taken by v1.9 after the rollback: it holds the new keys, and the v1.8 charts would bring the VM or the cluster up outside its VPC.

A migration does not run twice. After upgrading again, run `KUBECTL_CONTEXT=<management cluster> bash 73 finish` from the same directory.

### Backups taken before the upgrade

A backup keeps the values of its time. Restoring a VMInstance, or rebuilding a deleted Kubernetes cluster, from a v1.8 backup moves the old keys to the new ones by itself.

On cozyplane, if the backup does not say which network was the VM's main interface, the RestoreJob fails and names the network. The data is restored by then: set `primaryInterface` or `additionalInterfaces` on the VMInstance and remove the old keys, and the VM starts.

A v1.8 backup does not record a VM's cozyplane address. A VM that still exists keeps its address when it is restored in place. A VM that was deleted gets a new one, so update DNS records and firewall rules that name the old address.
