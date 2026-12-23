---
title: "GPU worker disk for Kairos pools"
linkTitle: "Kairos GPU worker disk"
description: "Build, publish and keep the worker disk that a Kairos GPU pool boots."
weight: 46
---

{{% warning %}}
This page describes unreleased `next` documentation. What it says about pools is read from the pool chart and its tests, except where it says that a step was run on a cluster. The case of a missing disk has not been run on a cluster.
{{% /warning %}}

A Kubernetes worker pool on Kairos takes GPUs only when its disk carries the NVIDIA driver. Cozystack does not ship that disk, because NVIDIA's binaries may not go to a public registry. The hoster builds it with a recipe from the Cozystack repository, keeps it in a private registry and names that registry in a [`WorkerClass`]({{% ref "/docs/next/kubernetes/worker-classes" %}}). The recipe takes NVIDIA's data-center driver for whole GPUs or the vGPU guest driver for [vGPU](#vgpu), one driver per disk.

Two things are yours to keep in order:

- **The new disk has to be in the registry before you install a platform release.** A pool that needs it and does not find it can lose its only worker.
- **The disks of earlier releases have to stay there while a pool still boots them.** An upgrade leaves existing pools on their old disk, unless it adds or removes a pool setting, or changes the default of one they leave unset.

## Before every platform upgrade

Each Cozystack release carries one disk tag per Kubernetes minor, and the tag changes whenever the platform's own Kairos disk does. Nothing warns you about a changed tag, so compare the two releases yourself:

1. Read the tag of the installed release and of the new one. Put in your two releases and your minor:

   ```bash
   for release in INSTALLED_RELEASE NEW_RELEASE; do
     echo "${release}:"
     curl --fail --silent --show-error --location \
       "https://raw.githubusercontent.com/cozystack/cozystack/${release}/packages/apps/kubernetes-nodes/images/kairos-worker-v1.35.tag"
   done
   ```

   The tag is the part after the last `:`, without the `@sha256:` digest that may follow it, for example `v1.35.6-039bc844ece0`. If it is the same in both releases, there is nothing to build.

   Write a release with its `v`, for example `v1.8.1`. If the name is right, a 404 means that the release has no Kairos disk for this minor. For the installed release that is no problem, the new disk just has to be built.

2. [Build the disk](#build-the-disk) from the new release and push it to every repository that a `WorkerClass` for GPU pools names. Each driver has its own repository.

3. Check that the registry has it, with the new release's tag from step 1 as `NEW_TAG`. Repeat this for each of these repositories and for every Kubernetes minor your GPU pools use or may be raised to:

   ```bash
   docker buildx imagetools inspect registry.example.org/kairos-worker-nvidia:NEW_TAG
   ```

### If the disk is missing

A pool asks for the disk of the installed release when it gets new machine templates. That happens when the pool is created, when it moves to another class, when its `version`, its `templateRevision` or another setting of its workers changes, and when an upgrade adds or removes a pool setting, or changes the default of one the pool leaves unset.

If the registry does not have that tag, the new workers cannot start. A new pool stays without workers. An existing GPU pool loses one: its `maxUnavailable` is 1 unless you set it, since the replacement may need the GPU the old worker holds, so the old worker is removed without waiting for it. **A pool with a single GPU worker is then left with none.** The other workers of a larger pool keep running on their old disk.

To recover, push the disk under the missing tag. The import is retried, and the workers start once the image is there.

## Build the disk

You need an amd64 machine with Docker and its buildx plugin, `git` and `make`, and NVIDIA's driver as a `.run` file. The example below uses the data-center driver, and [vGPU](#vgpu) says what differs for the guest driver. The driver has to support the kernel of the worker disk. 595.91.07 builds on its Linux 7.3. The build needs internet access, and it runs a privileged container that uses the Docker socket, so it needs a Docker daemon that runs as root. The recipe uses NVIDIA's open kernel modules, which need a GPU of the Turing generation or later, and for vGPU one of the Ada Lovelace generation or later.

`NEW_RELEASE` is the release you are about to install, and `NEW_TAG` is its disk tag, read as in step 1 above. For the first GPU pool on a platform you already run, use the installed release and its tag instead.

```bash
git clone --branch NEW_RELEASE --depth 1 https://github.com/cozystack/cozystack.git cozystack-NEW_RELEASE
make --directory cozystack-NEW_RELEASE/packages/apps/kubernetes-nodes/images/kairos-worker-nvidia image \
  MINOR=v1.35 \
  NVIDIA_RUN="$PWD/NVIDIA-Linux-x86_64-595.91.07.run" \
  DISK_REPO=registry.example.org/kairos-worker-nvidia
docker login registry.example.org
docker push registry.example.org/kairos-worker-nvidia:NEW_TAG
```

The repository must not let anyone pull the disk without credentials, because the disk carries NVIDIA's binaries. Check it right after the push. Run the same command with your login and then with an empty Docker configuration:

```bash
docker manifest inspect registry.example.org/kairos-worker-nvidia:NEW_TAG
docker --config "$(mktemp --directory)" manifest inspect registry.example.org/kairos-worker-nvidia:NEW_TAG
```

The first has to print a manifest. That proves the name, the tag and the connection, so the second has to fail, with whatever error the registry gives. If the second prints a manifest too, repeat it on a machine that never logged in to this registry, since Docker can still find a login in the system's credential store. If it prints one there as well, the disk is open to everyone: close the repository before you go on.

The build puts the driver on the platform's own worker image and checks the image, without a GPU. It leaves the disk in the local Docker under the tag of that release and pushes nothing. Run one build at a time on a Docker host. Build one disk for each Kubernetes minor your GPU pools use or may be raised to. For another minor, repeat only `make` and `docker push`, with that minor and its tag.

Never push another disk under a tag you have already used. To change the driver without changing the release, use a new repository and a new `WorkerClass`, then move the pools to that class.

## Let the nodes pull it

The nodes of the management cluster pull the disk with their own container runtime. Any node where the import can run needs access, normally every node of the management cluster. Give these nodes the credentials of your registry in the configuration of their container runtime. On Talos that is an `auth` entry under `machine.registries.config`, as in the [air-gapped installation]({{% ref "/docs/next/install/kubernetes/air-gapped" %}}), with the host of your registry as the key, here `registry.example.org`. If the registry has its own port, the key includes it. A running Talos node uses new credentials only after a reboot, so reboot such nodes one at a time. A pool and its tenant get no Secret with them.

## Offer the disk

Create a `WorkerClass` that names the repository without a tag and lists the GPU mode the disk serves:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkerClass
metadata:
  name: nvidia-passthrough
spec:
  bootstrapProvider: kairos
  bootstrapConfig:
    imageRepository: registry.example.org/kairos-worker-nvidia
  infrastructureProvider: kubevirt
  gpu:
    modes:
      - passthrough
```

Nothing checks the disk against `gpu.modes`. A class that lists a mode its disk has no driver for gives workers whose GPU does not work.

A tenant then names the class and a [GPU class]({{% ref "/docs/next/operations/configuration/gpu-classes" %}}) in the pool:

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: KubernetesNodes
metadata:
  name: example-gpu
  namespace: tenant-example
spec:
  cluster: example
  version: v1.35
  workerClassName: nvidia-passthrough
  instanceType: u1.xlarge
  diskSize: 40Gi
  minReplicas: 1
  maxReplicas: 2
  gpus:
    - className: example-whole-gpu
```

Set `diskSize`, because the default 20Gi is too small for these workers. Kairos keeps several copies of the system on the disk, so each GB the driver adds takes about 8 GB. With driver 595.91.07 the system partitions take about 18 GiB, and the default leaves under 2 GiB for container images and everything else the worker stores. A CUDA image alone can be larger than that. 40Gi leaves about 20 GiB.

Changing `diskSize` on an existing pool replaces its workers, and the new ones ask for the disk of the installed release. Check first that the registry has it, or [a pool with one GPU worker is left with none](#if-the-disk-is-missing).

The driver alone does not let pods request a GPU. For that the tenant cluster needs its GPU addon, `addons.gpuOperator.enabled: true` in its `Kubernetes` resource, which is off by default.

A Kairos pool takes GPUs through `className` only, and Kairos workers start at Kubernetes v1.35.

## vGPU

A vGPU worker needs a disk of its own, with NVIDIA's vGPU guest driver. The build, the tags and the registry rules are the same, and these points differ:

- **GPU.** The cards need to be of the Ada Lovelace generation or later. NVIDIA [does not support](https://docs.nvidia.com/vgpu/latest/grid-vgpu-user-guide/installing-grid-vgpu-display-drivers.html) its open kernel modules for vGPU on older ones, and the recipe builds no others.
- **Driver.** Pass the Linux guest driver, the `.run` file with `grid` in its name. It has to be compatible with the vGPU manager on your GPU hosts, and with the kernel of the worker disk.
- **Repository and class.** Use a separate repository, for example `DISK_REPO=registry.example.org/kairos-worker-nvidia-vgpu`, and a separate `WorkerClass` with that repository in `imageRepository` and `vgpu` in `gpu.modes`. Name this repository in every command on this page that names the disk: the push, the check that nobody can pull it without credentials, and the check before an upgrade. A pool can use that class only in a tenant [entitled to vGPU]({{% ref "/docs/next/virtualization/vgpu-licensing#platform-preparation" %}}), also when the pool has no GPUs.
- **GPU class.** The pool's `className` names a [vGPU class]({{% ref "/docs/next/operations/configuration/gpu-classes#platform-licensed-vgpu" %}}). Set `diskSize: 40Gi` here too, for the [same reason](#offer-the-disk).

### License

The license comes from the `license` of the `GPUClass`. The platform attaches the token to each worker as a CD-ROM, and the disk reads it before NVIDIA's license client starts. Never put a token on the disk. The build fails if it finds a `.tok` file in the image.

A class without a `license` attaches no CD-ROM. The worker still joins, but its vGPU stays unlicensed. BYOL is not supported on this disk, because it clears the token directory at every start of the license client.

A new token reaches a worker only with a new VMI, not with a reboot of its system. The token is not part of the pool's machine templates, so a new `templateRevision` does not bring it to the workers. In a [token rotation]({{% ref "/docs/next/virtualization/vgpu-licensing#rotation-and-entitlement-changes" %}}), [replace the workers](#replace-the-workers) of each pool that uses the class before you disable leasing on the old allocation.

### Replace the workers

Delete the pool's Machines in the management cluster one at a time. The pool creates a new worker for each once the old Machine is gone. **Data on the old worker's disk is lost**, local volumes included, so move it off first.

List the Machines first, where the Kubernetes resource is named `example` and the pool `example-gpu`:

```bash
kubectl --context YOUR_CONTEXT --namespace tenant-example get machines.cluster.x-k8s.io \
  --selector cluster.x-k8s.io/deployment-name=kubernetes-example-gpu
kubectl --context YOUR_CONTEXT --namespace tenant-example delete machines.cluster.x-k8s.io MACHINE_NAME
```

The new worker boots the disk that the pool's templates name now, so the registry still has to have that disk. The old worker is gone before the new one is ready, so a pool with one GPU worker has none in the meantime. After each deletion, the last one included, wait until the new worker is ready and [has its license](#check-the-license). For a pool without an SSH key, look for the worker's lease on the license server instead.

The deletion drains the worker first, and the drain has no time limit. A PodDisruptionBudget in the tenant cluster can stop it for good. This happens when the budget allows no eviction at all, or when the pods it protects can run only on the new worker, as in a pool with one GPU worker that cannot grow. The pool does not create the replacement before the drain ends. The `delete` command then does not return. In another terminal, the Machine shows what it waits for, with up to three pods for each reason:

```bash
kubectl --context YOUR_CONTEXT --namespace tenant-example get machines.cluster.x-k8s.io MACHINE_NAME \
  --output jsonpath='{.status.conditions[?(@.type=="Deleting")].message}'
```

If it names a disruption budget, relax the budget in the tenant cluster until the new worker is ready, or delete those pods there. Pods that fit on no other worker are then down until the new one runs them. The message can also name volumes that are still attached to the old worker. That wait has no time limit either.

This was run on a cluster for a class that got its license after the worker had started. The host then had free GPUs. With none free, the new worker can start once the VM of the old one has stopped and released its GPU, unless another VM takes that GPU first. That case was not run, and neither was a drain held up by a PodDisruptionBudget. A change from one token to another was not run either. In a rotation, check on the license server that the first new worker holds its lease on the new allocation before you replace the others.

### Check the license

The journal with the reason for a failure is on the worker, so the pool needs [an SSH key]({{% ref "/docs/next/kubernetes/worker-classes#ssh-access" %}}). Set it when you create the pool, because adding it later replaces the workers. On the worker:

```bash
nvidia-smi --query | grep "License Status"
sudo journalctl --boot --unit nvidia-driver.service --unit cozystack-vgpu-license.service --unit nvidia-gridd.service
```

`Licensed` can take a moment after boot. If it does not appear, the journal has the reason:

- `nvidia-driver.service` failed: the driver did not load or did not find the GPU, so the license client did not start. The driver's own messages are in the kernel log, `sudo journalctl --boot --dmesg | grep NVRM`. Check that the driver fits the vGPU manager on the host and the GPU.
- `no GPULICENSE CD-ROM with a license token on this worker`: the `GPUClass` has no `license`, or the worker started before it had one. Set the license, then [replace the workers](#replace-the-workers).
- `cozystack-vgpu-license.service` failed: the disk could not read the CD-ROM, and the license client did not start. Start it again with `sudo systemctl restart nvidia-gridd.service`, which reads the CD-ROM once more. If it fails again, fix what the journal names and [replace the worker](#replace-the-workers). The worker stays in the cluster meanwhile.
- The token was read, but there is no license: check that the worker [reaches the license server]({{% ref "/docs/next/virtualization/vgpu-licensing#license-server-connectivity" %}}).

## Before you delete an old disk

A pool that stays on its old disk after an upgrade boots it for every new worker, also when the autoscaler adds one or a failed worker is replaced. This lists the disk in the machine templates of every pool:

```bash
kubectl --context YOUR_CONTEXT get kubevirtmachinetemplates.infrastructure.cluster.x-k8s.io --all-namespaces \
  --output custom-columns='NAMESPACE:.metadata.namespace,TEMPLATE:.metadata.name,DISK:.spec.template.spec.virtualMachineTemplate.spec.dataVolumeTemplates[*].spec.source.registry.url'
```

A tag may go only when it is in no line of this list and is not the tag of the installed release, of one you are about to install, or of one you may roll back to. New pools and new templates ask for those, and the list does not show that.

An annotation on the pool's MachineDeployment also says that a pool stayed on its old templates, but not which disk they boot:

```bash
kubectl --context YOUR_CONTEXT get machinedeployments.cluster.x-k8s.io --all-namespaces \
  --output custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,HELD:.metadata.annotations.workerclasses\.cozystack\.io/held'
```

To move such a pool to the disk of the installed release, set a new value in its `templateRevision`. That replaces its workers one by one, unless you set a higher `maxUnavailable`, so check first that the registry has the new tag. The old disk can stay in the list after the move, because the pool's previous template is kept for a while.
