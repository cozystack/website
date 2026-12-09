---
title: "Upgrading Talos and Kubernetes on Management Nodes"
linkTitle: "Upgrading Talos and Kubernetes"
description: "Move the management cluster to a new Talos or Kubernetes release one node at a time with talm: drain, upgrade, uncordon, check."
weight: 15
---

This guide upgrades the Talos Linux release and the Kubernetes version of the nodes that run Cozystack itself, one node at a time, with [talm]({{% ref "/docs/next/install/kubernetes/talm" %}}). It assumes the cluster was installed with talm and that you work from the same talm project directory, with its `Chart.yaml`, `values.yaml`, `secrets.yaml` and `nodes/` files.

Upgrading Cozystack itself is a separate procedure, described in [Upgrading Cozystack]({{% ref "/docs/next/operations/cluster/upgrade" %}}). Tenant Kubernetes clusters are upgraded through their own `Kubernetes` and `KubernetesNodes` resources, not with talm.

## What talm upgrades

- **Talos** is upgraded with `talm upgrade`. It installs the Talos image named by `image` in the project's `values.yaml`, or by `--image` when passed, and reboots the node into it. Bumping `values.yaml::image` is enough; the node files do not have to be regenerated first.
- **Kubernetes** is not upgraded by `talm upgrade`, and talm does not ship `talosctl upgrade-k8s`. The version is part of the machine config: it is `templateOptions.kubernetesVersion` in `Chart.yaml`, and `talm apply` sends the kubelet and control-plane images for that version to the node.

Upgrade Talos on all nodes first and Kubernetes afterwards, unless the release notes of the target versions say otherwise. Check that the Kubernetes version you move to is supported by the Talos release on the nodes.

## Before you start

1. Back up the talm project, at least `secrets.yaml`, `talosconfig`, `Chart.yaml`, `values.yaml` and `nodes/`. Keep them in git if possible.
2. Check that the cluster is healthy: every node `Ready`, all Cozystack HelmReleases ready, etcd healthy and no faulty storage resources.

   ```bash
   kubectl get nodes
   kubectl get hr -A | grep -v True
   talm -f nodes/node1.yaml etcd status
   kubectl exec -n cozy-linstor deploy/linstor-controller --container=linstor-controller -- linstor resource list --faulty
   ```

3. Read the caveats below. Two of them can turn a routine upgrade into a downgrade or a node stuck in `rebooting`.

## Caveats

### `talm init --update` resets the Talos image

`talm init --update` rewrites `Chart.yaml` and `values.yaml` from the preset when you accept its prompt for those files, or with `--force`. `values.yaml::image` then goes back to the installer the preset ships, and `talosVersion` and `kubernetesVersion` in `Chart.yaml` go back to the preset's values, without an error or a warning. Since `talm upgrade` takes its target from `values.yaml`, an upgrade run right after such an update can move nodes to an older Talos than they run.

If you updated talm itself, run `talm init --update` first, diff `Chart.yaml` and `values.yaml` against git, and restore your `image`, `talosVersion` and `kubernetesVersion` before upgrading any node. Details are in [Updating to a Newer Talm Release]({{% ref "/docs/next/install/kubernetes/talm#updating-to-a-newer-talm-release" %}}).

### The first reboot on Talos v1.13 or later can hang on ZFS

The ZFS extension exports the pool on shutdown, and while DRBD holds the zvols, that export blocks and the node stays in `rebooting` until it is power-cycled. The talm `cozystack` preset turns the export off, but a running node keeps the setting it booted with: on a node that already runs Talos v1.13.0 or later and has not yet rebooted with the new setting, the reboot inside `talm upgrade` still exports and can hang. Talos v1.13.0 to v1.13.3 always export, whatever the setting.

For such a node, bring DRBD down before the upgrade, as described in [ZFS pool export on shutdown]({{% ref "/docs/next/install/kubernetes/talm#one-time-reboot-on-a-running-cluster" %}}). The procedure below includes it as an optional step.

## Upgrade Talos, one node at a time

1. Set the target image in `values.yaml`:

   ```yaml
   image: "ghcr.io/cozystack/cozystack/talos:<version>"
   ```

   Use the Talos image that ships with the Cozystack release you run. Leave `templateOptions.talosVersion` in `Chart.yaml` at the version the nodes run now; raise it only after every node runs the new release.

2. Pick one node and drain it:

   ```bash
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
   ```

   Draining before the upgrade shows problems, such as a PodDisruptionBudget that does not allow an eviction, while the node is still running.

3. Only for a node affected by the ZFS caveat above: bring DRBD down and check that no zvol has a holder left, following steps 2 and 3 of the [one-time reboot procedure]({{% ref "/docs/next/install/kubernetes/talm#one-time-reboot-on-a-running-cluster" %}}).

4. Upgrade the node:

   ```bash
   talm upgrade -f nodes/<node>.yaml
   ```

   Before the upgrade starts, talm checks with Talos's own compatibility rules that the node can move from its current release to the target, and refuses a move that is too far forward or a downgrade Talos does not allow. After the node reboots, talm waits (90 seconds by default, `--post-upgrade-reconcile-window` to change it) and compares the running Talos version with the target, which catches a node that silently rolled back to its previous release. On success it writes the new image into `machine.install.image` of the node file, so a later `talm apply` does not pin the node back.

5. Wait until the node is `Ready` again, then return it to scheduling:

   ```bash
   kubectl get node <node>
   kubectl uncordon <node>
   ```

6. Check the cluster before moving on: etcd healthy with all members, DRBD resources resynced and nothing faulty.

   ```bash
   talm -f nodes/<node>.yaml etcd status
   kubectl exec -n cozy-linstor deploy/linstor-controller --container=linstor-controller -- linstor resource list --faulty
   ```

   Do not start the next node while a resource is still syncing or faulty. With replicated storage, two nodes down at the same time can take away the quorum of a volume.

7. Repeat steps 2 to 6 for every node. On control-plane nodes keep etcd in mind: with three members, only one may be down at a time.

Commit the updated node files after the last node.

## Upgrade Kubernetes, one node at a time

Kubernetes moves one minor version at a time. To cross several minors, repeat this procedure for each one.

1. Set the target version in `Chart.yaml`:

   ```yaml
   templateOptions:
     kubernetesVersion: "v1.36.5"
   ```

2. Preview what will change on the first node:

   ```bash
   talm apply --dry-run -f nodes/<node>.yaml
   ```

   The diff should show the kubelet and control-plane component images moving to the new version, and nothing else you did not intend.

3. Drain the node, apply, wait for `Ready`, uncordon:

   ```bash
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
   talm apply -f nodes/<node>.yaml
   kubectl get node <node>
   kubectl uncordon <node>
   ```

4. Check the node runs the new version and the cluster is healthy, as in step 6 of the Talos procedure:

   ```bash
   kubectl get nodes -o wide
   ```

5. Repeat for every node, control-plane nodes first.

{{% alert color="warning" %}}
Downgrading Kubernetes is not supported. Before applying, make sure `kubernetesVersion` is not lower than what the cluster runs, in particular after a `talm init --update`, which resets it to the preset's value.
{{% /alert %}}

## After the upgrade

Once every node runs the new Talos release, raise `templateOptions.talosVersion` in `Chart.yaml` to match. When this crosses into a new Talos configuration contract (for example v1.14), node files rendered for the previous contract have to be re-rendered with `talm template -I`; save any hand-written content below the modeline first, since `-I` rewrites the file body. See [Keeping charts in sync after a binary upgrade](https://talm.cozystack.io/operations/upgrading/) in the talm documentation.
