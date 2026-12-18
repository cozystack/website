---
title: "Getting a Talos Linux image for Cozystack"
linkTitle: "Talos image"
description: "How to get the installer, ISO, disk images or PXE assets of any Talos Linux version, with the extensions Cozystack needs, from the Talos Image Factory."
weight: 5
---

A Cozystack node on Talos Linux needs a Talos image with the DRBD and ZFS system extensions, plus firmware and microcode for its hardware. The [Talos Image Factory](https://factory.talos.dev) builds such an image for any Talos version, so you can pick the version you need yourself and do not have to wait for a Cozystack release to ship one.

## The schematic

Image Factory describes an image with a schematic. This one contains the same extensions as the Talos images Cozystack has been publishing:

```yaml
customization:
  systemExtensions:
    officialExtensions:
      - siderolabs/amd-ucode
      - siderolabs/amdgpu
      - siderolabs/bnx2-bnx2x
      - siderolabs/intel-ice-firmware
      - siderolabs/i915
      - siderolabs/intel-ucode
      - siderolabs/qlogic-firmware
      - siderolabs/drbd
      - siderolabs/zfs
```

Its ID is:

```
be66fdc8a38c2f517f33cba0a6daa7ab97ff87d51e8ca7d2160e45911ba09cf5
```

The ID is derived from the schematic alone and does not depend on the Talos version. The same ID works for every Talos release, and Image Factory picks the extension builds that match the version you request. It also works for both amd64 and arm64.

To see what an ID contains:

```bash
curl https://factory.talos.dev/schematics/be66fdc8a38c2f517f33cba0a6daa7ab97ff87d51e8ca7d2160e45911ba09cf5
```

`drbd` and `zfs` are the extensions Cozystack itself needs. The rest are firmware and microcode for common server hardware and do nothing on machines that do not use them. If your hardware needs something else, such as an NVIDIA driver, edit the list and register your own schematic:

```bash
curl -X POST --data-binary @schematic.yaml https://factory.talos.dev/schematics
# {"id":"<your schematic ID>"}
```

## Choosing a Talos version

- Cozystack requires Kubernetes 1.33 or newer. The Talos release you pick has to support the Kubernetes version your cluster runs; see the support matrix of that release, for example [Talos 1.14](https://docs.siderolabs.com/talos/v1.14/getting-started/support-matrix).
- Take the latest patch release of a Talos minor. The available versions are listed at <https://factory.talos.dev/versions>.
- When upgrading across minors, go through each minor's latest patch in turn: Talos tests upgrades between adjacent minors only.
- If you manage nodes with talm, use a talm release that supports the target Talos version.

## Image references

Replace `<ID>` with the schematic ID and `<VERSION>` with the Talos version, for example `v1.14.8`.

| What | Reference |
|---|---|
| Installer image: talm `image:`, `talosctl upgrade --image`, boot-to-talos | `factory.talos.dev/installer/<ID>:<VERSION>` |
| ISO | `https://factory.talos.dev/image/<ID>/<VERSION>/metal-amd64.iso` |
| Raw disk image for bare metal or a cloud image import | `https://factory.talos.dev/image/<ID>/<VERSION>/metal-amd64.raw.xz` |
| NoCloud disk image | `https://factory.talos.dev/image/<ID>/<VERSION>/nocloud-amd64.raw.xz` |
| PXE kernel | `https://factory.talos.dev/image/<ID>/<VERSION>/kernel-amd64` |
| PXE initramfs | `https://factory.talos.dev/image/<ID>/<VERSION>/initramfs-amd64.xz` |
| iPXE script | `https://pxe.factory.talos.dev/pxe/<ID>/<VERSION>/metal-amd64` |

For arm64, replace `amd64` with `arm64`. The installer image is multi-arch. Image Factory builds ISOs and disk images on the first request, so the first download of a new version can take a few minutes to start.

## Upgrading Talos on an existing cluster

These steps apply whether the nodes currently run a Cozystack-built image (`ghcr.io/cozystack/cozystack/talos`) or an Image Factory one: the extensions are the same, so moving to Image Factory needs nothing beyond the new image reference.

1.  In the talm project, set `image` in `values.yaml` at the project root:

    ```yaml
    image: "factory.talos.dev/installer/be66fdc8a38c2f517f33cba0a6daa7ab97ff87d51e8ca7d2160e45911ba09cf5:<VERSION>"
    ```

1.  Upgrade one node at a time:

    ```bash
    talm upgrade -f nodes/<node>.yaml
    ```

    talm takes the target from `values.yaml` and, once the node is running it, writes the new image into the node file.

1.  Before moving to the next node, wait until:

    - the node is `Ready` in `kubectl get nodes`;
    - on control-plane nodes, `talm etcd status -f nodes/<node>.yaml` shows every member healthy;
    - `linstor resource list --faulty` is empty (with `alias linstor='kubectl exec -n cozy-linstor deploy/linstor-controller -- linstor'`).

After the upgrade, `talm get extensions -f nodes/<node>.yaml` lists the same extensions as before, plus a `schematic` entry that records the Image Factory ID.

A Talos upgrade does not change the Kubernetes version. Upgrade Kubernetes separately.

## Air-gapped clusters

Copy the installer image into a registry the nodes can reach and use the copy as the image reference:

```bash
crane copy factory.talos.dev/installer/<ID>:<VERSION> registry.example.com/talos/installer/<ID>:<VERSION>
```

If you need the whole Image Factory inside your network, it is open source and can be [self-hosted](https://github.com/siderolabs/image-factory).
