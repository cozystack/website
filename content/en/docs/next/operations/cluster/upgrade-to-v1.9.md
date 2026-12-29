---
title: "Upgrading from v1.8 to v1.9"
linkTitle: "Upgrading to v1.9"
description: "What changes when a Cozystack v1.8 cluster is upgraded to v1.9, and what has to be done before and after the upgrade."
weight: 9
---

This page lists the changes Cozystack v1.9 makes to a cluster that runs v1.8, and the action each one needs. The upgrade itself follows the usual procedure in [Upgrading Cozystack]({{% ref "/docs/next/operations/cluster/upgrade" %}}). A cluster on v1.7 or earlier is upgraded to v1.8 first; see [Upgrading from v1.7 to v1.8]({{% ref "/docs/next/operations/cluster/upgrade-to-v1.8" %}}).

## Before you upgrade

- Manifests, Terraform configurations and scripts that create VMInstance, Kubernetes or KubernetesNodes applications with a VPC or an extra network: rename the keys listed in [VPC and network value names](#vpc-and-network-value-names).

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

Existing applications need no action: a platform migration rewrites the values stored in the cluster during the upgrade. The [`default`]({{% ref "/docs/next/operations/configuration/variants#default" %}}) variant runs no platform migrations, so on such a cluster rename the keys in every affected application yourself.

The migration does its work after the new charts arrive, not before. A v1.8 chart given the new keys would ignore them and take a VM or a cluster out of its VPC, so the upgrade starts the `cozystack-vpc-values-migration-73` Job in `cozy-system`, and the Job rewrites an application's values once the v1.9 chart has refused them. For a short time after the upgrade the HelmRelease of each affected application is therefore not ready, with a message that says its values are no longer read. The running VM or cluster is not touched meanwhile. The Job's log lists every application it moved, and any it left: a suspended release, or one that sets an old key next to a new one.

Before rolling the platform back to v1.8, write the values back in the v1.8 shape while v1.9 is still installed, with the migration script from the v1.9 source tree (`packages/core/platform/images/migrations/migrations/73`):

```bash
KUBECTL_CONTEXT=<management cluster> bash 73 revert
```

After upgrading again, run `bash 73 finish` the same way: a migration does not run twice.

The v1.9 charts do not read the old keys. A release whose values still carry one is refused with an error that names the key to use instead, rather than applied with the old key ignored. This is what happens to a manifest, a Terraform configuration or a script kept outside the cluster that still uses the old names after the upgrade, so edit those by hand.
