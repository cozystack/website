---
title: "GPU worker disk for Kairos pools"
linkTitle: "Kairos GPU worker disk"
description: "Build, publish and keep the worker disk that a Kairos GPU pool boots."
weight: 46
---

{{% warning %}}
This page describes unreleased `next` documentation. What it says about pools is read from the pool chart and its tests. The case of a missing disk has not been run on a cluster.
{{% /warning %}}

A Kubernetes worker pool on Kairos takes GPUs only when its disk carries the NVIDIA driver. Cozystack does not ship that disk, because NVIDIA's binaries may not go to a public registry. The hoster builds it with a recipe from the Cozystack repository, keeps it in a private registry and names that registry in a [`WorkerClass`]({{% ref "/docs/next/kubernetes/worker-classes" %}}). The recipe covers whole GPUs with NVIDIA's data-center driver. It refuses the vGPU guest driver.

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

   A 404 for the installed release means that it ships no Kairos disk yet, so the new disk has to be built. A 404 for the new release means that its name is wrong, or that it has no Kairos disk for this minor.

2. [Build the disk](#build-the-disk) from the new release and push it to every repository that a `WorkerClass` for GPU pools names. Each driver has its own repository.

3. Check that the registry has it, with the new release's tag from step 1 as `NEW_TAG`. Repeat this for each of these repositories and for every Kubernetes minor your GPU pools use or may be raised to:

   ```bash
   docker buildx imagetools inspect registry.example.org/kairos-worker-nvidia:NEW_TAG
   ```

### If the disk is missing

A pool asks for the disk of the installed release when it gets new machine templates. That happens when the pool is created, when its `version`, its class, its `templateRevision` or another setting of its workers changes, and when an upgrade adds or removes a pool setting, or changes the default of one the pool leaves unset.

If the registry does not have that tag, the new workers cannot start. A new pool stays without workers. An existing GPU pool loses one: its `maxUnavailable` is 1 unless you set it, since the replacement may need the GPU the old worker holds, so the old worker is removed without waiting for it. **A pool with a single GPU worker is then left with none.** The other workers of a larger pool keep running on their old disk.

To recover, push the disk under the missing tag. The import is retried, and the workers start once the image is there.

## Build the disk

You need an amd64 machine with Docker and its buildx plugin, `git` and `make`, and NVIDIA's data-center driver as a `.run` file. The driver has to support the kernel of the worker disk. 595.91.07 builds on its Linux 7.3. The build needs internet access, and it runs a privileged container that uses the Docker socket, so it needs a Docker daemon that runs as root. The recipe uses NVIDIA's open kernel modules, which need a GPU of the Turing generation or later.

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

The nodes of the management cluster pull the disk with their own container runtime. Give every node that can run the import the credentials of your registry in the configuration of its container runtime. On Talos that is an `auth` entry under `machine.registries.config`, as in the [air-gapped installation]({{% ref "/docs/next/install/kubernetes/air-gapped" %}}), with the host of your registry as the key, here `registry.example.org`. A running Talos node uses new credentials only after a reboot, so reboot such nodes one at a time. A pool and its tenant get no Secret with them.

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
