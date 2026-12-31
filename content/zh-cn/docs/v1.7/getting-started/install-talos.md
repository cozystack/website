---
title: 1. 安装 Talos Linux
linkTitle: 1. 安装 Talos
description: 使用 cozystack/boot-to-talos 在任意机器上安装 Talos Linux。
weight: 10
aliases:
- /docs/v1.7/getting-started/first-deployment
- /docs/v1.7/getting-started/deploy-cluster
source_digest: sha256:b2f0e52312f8c5a6d6745670aa1313c5b57372232eaa8bb63bc4e9e4a11187ed
l10n: mt
translation_review: auto-reviewed
---

## 开始之前

请确保你的节点（裸金属服务器或虚拟机）满足
[硬件要求](/docs/v1.7/getting-started/requirements/)。

## 目标

在本步骤中，你将在已运行其他 Linux 发行版的裸金属服务器或虚拟机上安装 Talos Linux。

本教程使用 `boot-to-talos`——由 Cozystack 团队为采用 Cozystack 的用户和团队打造的易用 CLI 工具。
此外还有多种[为 Cozystack 安装 Talos Linux](/docs/v1.7/install/talos/) 的方式，本文未采用，它们在各自独立的指南中另有介绍。

## 安装步骤

### 1. 安装 `boot-to-talos`

使用安装脚本安装 `boot-to-talos`：

```bash
curl -sSL https://github.com/cozystack/boot-to-talos/raw/refs/heads/main/hack/install.sh | sh -s
```

### 2. 运行安装程序以安装 Talos

运行 `boot-to-talos` 并输入配置值。
请务必使用 Cozystack 自有的 Talos 构建镜像，可在 [ghcr.io/cozystack/cozystack/talos](https://github.com/cozystack/cozystack/pkgs/container/cozystack%2Ftalos) 获取。

对于 Cozystack {{< version-pin "cozystack_tag" >}}，固定的 Talos 版本为 **{{< version-pin "talos" >}}**——出现提示时请覆盖安装程序的默认值：

```console
$ boot-to-talos
Target disk [/dev/sda]:
Talos installer image [ghcr.io/cozystack/cozystack/talos:v1.11.6]: ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}
Add networking configuration? [yes]:
Interface [eth0]:
IP address [10.0.2.15]:
Netmask [255.255.255.0]:
Gateway (or 'none') [10.0.2.2]:
Configure serial console? (or 'no') [ttyS0]:

Summary:
  Image: ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}
  Disk:  /dev/sda
  Extra kernel args: ip=10.0.2.15::10.0.2.2:255.255.255.0::eth0::::: console=ttyS0

WARNING: ALL DATA ON /dev/sda WILL BE ERASED!

Continue? [yes]:

2025/08/03 00:11:03 created temporary directory /tmp/installer-3221603450
2025/08/03 00:11:03 pulling image ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}
2025/08/03 00:11:03 extracting image layers
2025/08/03 00:11:07 creating raw disk /tmp/installer-3221603450/image.raw (2 GiB)
2025/08/03 00:11:07 attached /tmp/installer-3221603450/image.raw to /dev/loop0
2025/08/03 00:11:07 starting Talos installer
2025/08/03 00:11:07 running Talos installer {{< version-pin "talos" >}}
2025/08/03 00:11:07 WARNING: config validation:
2025/08/03 00:11:07   use "worker" instead of "" for machine type
2025/08/03 00:11:07 created EFI (C12A7328-F81F-11D2-BA4B-00A0C93EC93B) size 104857600 bytes
2025/08/03 00:11:07 created BIOS (21686148-6449-6E6F-744E-656564454649) size 1048576 bytes
2025/08/03 00:11:07 created BOOT (0FC63DAF-8483-4772-8E79-3D69D8477DE4) size 1048576000 bytes
2025/08/03 00:11:07 created META (0FC63DAF-8483-4772-8E79-3D69D8477DE4) size 1048576 bytes
2025/08/03 00:11:07 formatting the partition "/dev/loop0p1" as "vfat" with label "EFI"
2025/08/03 00:11:07 formatting the partition "/dev/loop0p2" as "zeroes" with label "BIOS"
2025/08/03 00:11:07 formatting the partition "/dev/loop0p3" as "xfs" with label "BOOT"
2025/08/03 00:11:07 formatting the partition "/dev/loop0p4" as "zeroes" with label "META"
2025/08/03 00:11:07 copying from io reader to /boot/A/vmlinuz
2025/08/03 00:11:07 copying from io reader to /boot/A/initramfs.xz
2025/08/03 00:11:08 writing /boot/grub/grub.cfg to disk
2025/08/03 00:11:08 executing: grub-install --boot-directory=/boot --removable --efi-directory=/boot/EFI /dev/loop0
2025/08/03 00:11:08 installation of {{< version-pin "talos" >}} complete
2025/08/03 00:11:08 Talos installer finished successfully
2025/08/03 00:11:08 remounting all filesystems read-only
2025/08/03 00:11:08 copy /tmp/installer-3221603450/image.raw → /dev/sda
2025/08/03 00:11:19 installation image copied to /dev/sda
2025/08/03 00:11:19 rebooting system
```

## 下一步

继续 Cozystack 教程，[使用 Talm 安装并引导 Kubernetes 集群](/docs/v1.7/getting-started/install-kubernetes/)。

扩展任务：

-   阅读 [Talos Linux 概览](/docs/v1.7/guides/talos/)，了解为什么 Talos Linux 是 Cozystack 的最佳操作系统选择，以及它为平台带来的优势。
-   进一步了解 [`boot-to-talos`](/docs/v1.7/install/talos/boot-to-talos/#about-the-application)。
-   访问 [github.com/cozystack/boot-to-talos](https://github.com/cozystack/boot-to-talos)，为其点个 Star！
