---
title: 使用 boot-to-talos 安装 Talos Linux
linkTitle: boot-to-talos
description: 使用 boot-to-talos 安装 Talos Linux，这款便捷的 CLI 工具只需一个 Talos 镜像即可完成安装。
weight: 5
aliases:
- /docs/v1.7/talos/install/kexec
source_digest: sha256:9a6f90f06f750dd129b42ebe45d5afcca36dc2891dcb00050b4a7f31bfd37d3c
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何在运行任意其他 Linux 发行版的主机上，使用 `boot-to-talos` 安装 Talos Linux。

`boot-to-talos` 由 Cozystack 团队开发，旨在帮助采用 Cozystack 的用户和团队顺利完成 Talos 安装——这是整个部署流程中最复杂的环节。
它完全在用户空间运行，除 Talos 安装镜像外没有任何外部依赖。

注意，Cozystack 提供自主构建的 Talos 镜像，这些镜像均经过测试，并针对运行 Cozystack 集群进行了优化。

## 版本兼容性

在 Talos 上安装 Cozystack 时，需要确保以下三个版本相互匹配：

| 组件 | 来源 | 匹配要求 |
| --- | --- | --- |
| 节点上的 **Talos** | 传递给 `boot-to-talos` 的 `-image` 标志 | 与你正在安装的 Cozystack 发行版随附的 Talos 版本一致 |
| 工作站上的 **`talosctl`** | 从 [siderolabs/talos 发布页面](https://github.com/siderolabs/talos/releases)单独下载 | 与写入节点的 Talos 版本的主版本号.次版本号（major.minor）一致 |
| **Cozystack** | 传递给 `helm upgrade --install cozy-installer` 的 `--version` 标志 | ——（基准版本，其余组件均以此为准） |

对于 **Cozystack {{< version-pin "cozystack_version" >}}**，固定的 Talos 版本为 **{{< version-pin "talos" >}}**
（[`packages/core/talos/images/talos/profiles/installer.yaml`](https://github.com/cozystack/cozystack/blob/{{< version-pin "cozystack_tag" >}}/packages/core/talos/images/talos/profiles/installer.yaml)）。
请使用 `ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}` 作为 `boot-to-talos` 的镜像，并下载 `talosctl` {{< version-pin "talos_minor" >}}.x。

{{% alert color="warning" %}}
`boot-to-talos` v0.7.x 内置了硬编码的默认镜像
（截至 v0.7.1 为 `ghcr.io/cozystack/cozystack/talos:v1.11.6`，参见
[`cmd/boot-to-talos/main.go`](https://github.com/cozystack/boot-to-talos/blob/v0.7.1/cmd/boot-to-talos/main.go)）。
如果你在打算运行 Cozystack {{< version-pin "cozystack_version" >}} 的集群上直接沿用交互提示中的该默认值，节点将安装 Talos v1.11，而 Cozystack 安装程序和 Talm 模板面向的是 Talos {{< version-pin "talos_minor" >}}——届时在引导阶段就会出现版本不匹配。请务必手动输入与目标 Cozystack 版本匹配的镜像（或在命令行中通过 `-image` 指定）。
{{% /alert %}}

## 安装模式

`boot-to-talos` 支持两种安装模式：

1. **boot**——从 Talos 安装镜像中提取内核和 initrd，并通过 kexec 机制直接引导。
2. **install**——准备运行环境，执行 Talos 安装程序，然后将安装好的镜像覆盖写入系统磁盘。

{{< note >}}
如果其中一种模式在你的系统上无法正常工作，请尝试另一种模式。不同操作系统可能对不同方式的兼容性有所差异。
{{< /note >}}

## 安装步骤

### 1. 安装 `boot-to-talos`

-   使用安装脚本：

    ```bash
    curl -sSL https://github.com/cozystack/boot-to-talos/raw/refs/heads/main/hack/install.sh | sh -s
    ```

-   或从 [GitHub 发布页面](https://github.com/cozystack/boot-to-talos/releases/latest)下载二进制文件：

    ```bash
    wget https://github.com/cozystack/boot-to-talos/releases/latest/download/boot-to-talos-linux-amd64.tar.gz
    ```

### 2. 运行并安装 Talos

运行 `boot-to-talos` 并输入配置参数。
请务必使用 Cozystack 自主构建的 Talos 镜像，位于 [ghcr.io/cozystack/cozystack/talos](https://github.com/cozystack/cozystack/pkgs/container/cozystack%2Ftalos)。


```console
Mode:
  1. boot – extract the kernel and initrd from the Talos installer and boot them directly using the kexec mechanism.
  2. install – prepare the environment, run the Talos installer, and then overwrite the system disk with the installed image.
Mode [1]: 2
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

## 关于本工具

`boot-to-talos` 是开源工具，托管在 [github.com/cozystack/boot-to-talos](https://github.com/cozystack/boot-to-talos)。
它包含一个用 Go 编写的 CLI 程序和一个 Bash 安装脚本，
并提供以下多种架构的构建版本：

- `linux-amd64`
- `linux-arm64`
- `linux-i386`

### 工作原理

安装 Talos Linux 并不要求了解这些内部步骤。

具体工作流程取决于所选模式：

#### Boot 模式

使用 **boot** 模式时，`boot-to-talos` 会执行以下步骤：

1.  **在内存中解压 Talos 安装程序**<br>
    将 Talos 安装容器的镜像层解压至临时 `tmpfs`。
    注意，此步骤无需安装 Docker。
2.  **提取内核与 initrd**<br>
    从 Talos 安装镜像中提取内核（`vmlinuz`）和初始内存盘（`initramfs.xz`）。
3.  **通过 kexec 加载内核**<br>
    使用 `kexec` 系统调用，附带所提供的内核命令行参数，将 Talos 内核和 initrd 加载至内存。
4.  **重启进入 Talos**<br>
    执行 `kexec --exec`，无需物理重启即可切换至 Talos 内核。启动后，即可应用 Talos 配置以完成安装。

#### Install 模式

使用 **install** 模式时，`boot-to-talos` 会执行以下步骤：

1.  **在内存中解压 Talos 安装程序**<br>
    将 Talos 安装容器的镜像层解压至临时 `tmpfs`。
    注意，此步骤无需安装 Docker。
2.  **构建系统镜像**<br>
    创建稀疏文件 `image.raw`，通过回环设备（loop device）暴露，并在 chroot 环境中执行 Talos *安装程序*。
    随后安装程序会完成分区、格式化，并写入 GRUB 与系统文件。
3.  **流式写入磁盘**<br>
    以 4 MiB 为块大小将 `image.raw` 复制到选定的块设备，并在每次写入后执行 `fsync`，确保数据在重启前已完全落盘。
4.  **重启系统**<br>
    通过命令 `echo b > /proc/sysrq-trigger` 立即重启并进入新安装的 Talos Linux。

## 后续步骤

安装完 Talos 后，请继续[安装并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。
