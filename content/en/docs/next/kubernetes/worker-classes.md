---
title: "Worker classes and Kairos pools"
linkTitle: "Worker classes"
description: "Choose the operating system of a managed Kubernetes worker pool with a WorkerClass."
weight: 15
---

{{% warning %}}

This page describes unreleased `next` documentation.

{{% /warning %}}

A `WorkerClass` holds the operating system settings of managed Kubernetes workers. The hoster creates the class, and a tenant names it in `workerClassName` of a `KubernetesNodes` pool. The pool keeps its own replicas, sizing, roles and health checks, and carries no operating system settings.

## Built-in classes

Cozystack installs two classes:

- `talos` runs Talos Linux on KubeVirt. Proxmox pools need a class of your own.
- `kairos` runs Kairos. Its workers join with kubeadm, need Kubernetes v1.35 or later and run on KubeVirt only.

No default class is set on a new installation. A pool that names no class is refused until the administrator sets one.

Set the default in the [application defaults]({{% ref "/docs/next/operations/configuration/application-defaults" %}}):

```yaml
applicationDefaults:
  kubernetesnodeses:
    workerClassName: talos
```

The default applies only when a pool is created, so changing it leaves existing pools alone.

When you upgrade from a release without WorkerClass, set the default after the upgrade has finished, because the older release skips an entry that has this field. Take `talos`, `kernelModules`, `osImage` and `proxmox.templateTags` out of the entry at the same time and move them to a class. The new release skips an entry that has one of them.

## Create a pool

The parent cluster has to exist and run the same Kubernetes minor version as the pool or a later one. The pool's name has to start with the name of the cluster and a hyphen:

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: KubernetesNodes
metadata:
  name: example-kairos
  namespace: tenant-example
spec:
  cluster: example
  workerClassName: kairos
  version: v1.35
  minReplicas: 2
  maxReplicas: 3
```

The API refuses an update that removes `workerClassName`. A client that replaces the whole spec has to send the class again, also when it came from the default.

### SSH access

Talos has no SSH server, so a Talos pool refuses `sshKeys`. A Kairos pool takes at most one public key and authorizes it for the user `kairos`:

```yaml
sshKeys:
  - "<SSH_PUBLIC_KEY>"
```

Without a key nobody can log in to the workers. Changing the key replaces the workers of the pool.

### GPUs

A Kairos pool takes GPUs only on a class that lists GPU modes in `gpu.modes`. The built-in `kairos` class lists none, because its disk has no NVIDIA driver. The hoster [builds a disk that has it]({{% ref "/docs/next/operations/configuration/kairos-gpu-worker-disk" %}}) and offers it in a class of its own. A Talos pool can use GPUs when the image of its class has the NVIDIA system extensions.

## Create a class

A class serves one infrastructure provider, `kubevirt` or `proxmox`, and only pools with the same `substrate` can use it.

### Talos

`bootstrapConfig` has to set `version`, `schematicID`, `imageFactoryURL` and `installerRepository`. It can also set `imageFactoryCA`, `registryMirrors`, `sysctls` and `kernelModules`:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkerClass
metadata:
  name: talos-thin
spec:
  bootstrapProvider: talos
  bootstrapConfig:
    version: v1.13.12
    schematicID: ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515
    imageFactoryURL: https://factory.talos.dev
    installerRepository: factory.talos.dev/installer
    kernelModules:
      - name: dm_thin_pool
  infrastructureProvider: kubevirt
```

`kernelModules` loads modules the image already has and adds none to it. The list also replaces the NVIDIA modules that a GPU pool loads on its own, so a class that serves GPUs has to name those too:

```yaml
kernelModules:
  - name: nvidia
    parameters:
      - NVreg_NvLinkDisable=1
  - name: nvidia_uvm
  - name: nvidia_drm
  - name: nvidia_modeset
```

On KubeVirt a class can boot its workers from the [worker image catalog]({{% ref "/docs/next/operations/configuration/platform-package" %}}) instead of the image factory:

```yaml
spec:
  infrastructureConfig:
    osImage:
      builtin:
        version: v1.13.12
        schematicID: ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515
```

On Proxmox a class lists the tags of the VM template in `infrastructureConfig.templateTags`. List every tag the template has and no others, otherwise the template is not found. If one of them is a Talos version, such as `talos-v1.13.12`, it has to match `bootstrapConfig.version`, or the pool fails.

### Kairos

A Kairos class names the repository of the worker disks, without a tag or a digest:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkerClass
metadata:
  name: kairos-mirror
spec:
  bootstrapProvider: kairos
  bootstrapConfig:
    imageRepository: registry.example.org/kairos-worker
  infrastructureProvider: kubevirt
```

Cozystack adds the tag that belongs to the installed release and the Kubernetes version of the pool, so the repository has to carry the same tags as the platform's own. The Cozystack source of the release names them in `packages/apps/kubernetes-nodes/images/`, for example in `kairos-worker-v1.35.tag`.

### Change the built-in classes

Set `platform.talos` of the `cozystack.kubernetes-worker-classes` Package. Settings you leave out keep the defaults of the release:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.kubernetes-worker-classes
spec:
  variant: default
  components:
    kubernetes-worker-classes:
      values:
        platform:
          talos:
            registryMirrors:
              docker.io:
                endpoints:
                  - https://registry.example.org
```

For a mirror of the Kairos disks set `platform.kairos.imageRepository` in the same place.

## When workers are replaced

Editing a class does not touch the workers of the pools that use it. A pool takes the edit the next time it gets new machine templates, and its workers are replaced if the new templates differ from the old ones. To apply the edit without waiting, set the pool's `templateRevision` to a new value.

A pool also gets new templates when it moves from one class to another, when its `version` or another setting of its workers changes, and when an upgrade adds or removes a pool setting or changes the default of one the pool leaves unset. Each of these brings in the edits its class has collected.

A pool cannot move between Talos and Kairos. Create a second pool on the other class, move the workloads there and delete the first pool. Data on the disks of its workers is lost with it.

Do not delete a class that pools still use. Such a pool keeps its workers, but its release fails until a class with that name exists again.

## Pools created before WorkerClass

An upgrade moves each older pool to a class without replacing its workers. The pool gets the class `talos` when its settings match that class. Otherwise it gets a class of its settings, named `legacy-` and a hash. New pools cannot use a `legacy-` class.

Three things do replace the workers of an older pool in the same upgrade:

- The `version` of the pool asks for another Kubernetes minor than its workers run. That is the case when `version` changed together with the upgrade, or earlier while the release of the pool was suspended or failing. A newer patch release of the same minor waits. If the Talos release of the pool does not support the new minor, or the control plane of the cluster runs an older one, the release of the pool fails instead, and the pool keeps its workers.
- The CPU, memory, instance type or GPUs of the pool, or a reservation or eviction threshold in its `kubelet` field, changed together with the upgrade. A reservation removed from a pool whose size comes only from its instance type is an exception: that change waits.
- The pool has `taints`, or `labels` other than `node-restriction.kubernetes.io` and `node.cluster.x-k8s.io` ones. The older release ignored these fields, so they can be in a pool without any effect until the upgrade. If the new release refuses one of the keys, such as a `node-role.kubernetes.io` label, the release of the pool fails instead, and the pool keeps its workers.

Any other change that needs new templates, such as another `diskSize`, waits if it comes together with the upgrade, unless one of the three things above replaces the workers anyway. To apply a change that waits, set `templateRevision` to a new value after the upgrade.

A job in the namespace of the pool does the move after the upgrade. Its log says which class the pool got, or why it stayed without one. The name of the job is the name of the pool's release and `-workerclass-migration`, cut to 63 characters:

```bash
kubectl logs --namespace tenant-example job/kubernetes-nodes-example-md0-workerclass-migration
```

A pool without a class goes on working with the settings it has, and the next upgrade of its release tries again. The pools of a ComputePlane always stay without a class.

To change the OS settings of a pool without a class, make one update that names a class, removes `talos`, `kernelModules`, `osImage` and `proxmox.templateTags`, and sets `templateRevision` to a new value. Without the new `templateRevision` the pool moves to the class but keeps its old workers. This does not work for the pools of a ComputePlane.

## Roll back to a release without WorkerClass

The older release reads the OS settings from the pool, so they have to be written back first. The tool for this is `workerclass-restore` in the Cozystack repository. Releases do not ship it as a binary, so run it from the source of the release you are leaving. It needs Go, Helm and a checkout of the release you are going back to, for its chart `packages/apps/kubernetes-nodes`.

1. Remove `workerClassName` from the `kubernetesnodeses` entry of the application defaults, and put back the OS settings the entry had before the upgrade. The older release skips the whole entry if this field stays.

2. Remove the Kairos pools. The older release runs Talos workers only, and the tool fails on a Kairos pool.

3. Run the tool without `--apply`. For every pool with a class it renders the older chart, checks that the pool would keep its workers, and prints the values without writing them:

   ```bash
   go run ./cmd/workerclass-restore \
     --kubeconfig /path/to/kubeconfig \
     --context example-context \
     --old-chart /path/to/old/cozystack/packages/apps/kubernetes-nodes \
     --all
   ```

   The check also fails for a Talos pool that got new templates the older chart cannot reproduce, and for one with a change that still waits for new templates, because the older chart applies it at once. Remove such a pool, and create it again after the rollback. Do not go on while the tool reports a pool as `failed`.

   The tool does not check the pools it reports as `skipped`: those without a class and those of a ComputePlane. The rollback can replace the workers of such a pool if it got new templates after the upgrade, or if a change still waits for them. Data on the disks of these workers is lost with them. After `--apply` it also skips the pools it has already restored.

4. Run the same command with `--apply`, then roll back.

5. Remove `templateRevision` from every ComputePlane and its node groups that set it. The older release ignores the field, but on the next upgrade a value left there can replace workers. Remove `taints` from the pools too, and `labels` other than the `node-restriction.kubernetes.io` and `node.cluster.x-k8s.io` ones, for the same reason.

6. Delete the HelmReleases `kubernetes-worker-classes` and `kubernetes-worker-classes-crds` in the namespace `cozy-system`. Their policies would go on refusing the pools the older release writes. Keep the Package `cozystack.kubernetes-worker-classes`, because it holds your settings for the next upgrade.

The tool also puts the annotation `workerclasses.cozystack.io/migration-hold` on the HelmRelease of each pool it writes, and a pool that has it is not moved to a class. Remove the annotation once the rollback is done, and the next upgrade moves the pool again.
