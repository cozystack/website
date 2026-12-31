---
title: 前置要求与工具链
linkTitle: 前置要求
description: 准备基础设施并安装工具链。
weight: 1
source_digest: sha256:8fb0450e6e1d0de653b8386f495d4267730cd807c4b457224c68b11a669d5764
l10n: mt
translation_review: auto-reviewed
---

## 工具链

你需要在工作站上安装以下工具：

-   [talosctl](https://www.talos.dev/{{< version-pin "talos_minor" >}}/talos-guides/install/talosctl/)，Talos Linux 的命令行客户端（请使用与 Cozystack {{< version-pin "cozystack_version" >}} 匹配的 {{< version-pin "talos_minor" >}}.x 系列版本）。
-   [kubectl](https://kubernetes.io/docs/tasks/tools/#kubectl)，Kubernetes 的命令行客户端。
-   [Talm](https://github.com/cozystack/talm?tab=readme-ov-file#installation)，Cozystack 自研的 Talos Linux 配置管理器：<br>
    
    ```bash
    curl -sSL https://github.com/cozystack/talm/raw/refs/heads/main/hack/install.sh | sh -s
    ```

## 硬件要求

运行本教程需要具备以下环境：

**集群节点：** 三台裸金属服务器或虚拟机。硬件配置要求取决于你的使用场景：

{{< include "docs/v1.7/install/_include/hardware-config-tabs.md" >}}

**存储：**
-   **主磁盘**：用于存放 Talos Linux、etcd 存储以及下载的镜像，需要低延迟。
-   **副磁盘**：用于存放用户应用数据（ZFS 存储池）。

**操作系统：**
-   任意 Linux 发行版，例如 Ubuntu。<br>
-   也有[其他安装方式](/docs/v1.7/install/talos/)，可以从任意 Linux 系统甚至无操作系统环境直接开始安装。

**BIOS/UEFI 设置：**
-   **Secure Boot。**<br>
    Talos Linux 自带预签名内核模块，可在启用 Secure Boot 时正常运行。在非 Talos 的 Ubuntu 宿主机上，默认的 piraeus-operator 流程会在集群内编译 DRBD；当启用 Secure Boot 时，生成的未签名模块会被内核锁定（kernel lockdown）机制拒绝加载。最简单的做法是在 BIOS/UEFI 中禁用 Secure Boot；或者按照 [Ubuntu + Secure Boot](/docs/v1.7/install/kubernetes/ubuntu-secure-boot/) 指南，在宿主机上预先安装经 DKMS 签名的 DRBD。

**网络：**
-   可路由的 FQDN 域名。<br>如果没有，可以使用带连字符格式（dash notation）的 [nip.io](https://nip.io/)。
-   所有节点位于同一二层（L2）网段。
-   关闭防欺骗（Anti-spoofing）。<br>
    Cozystack 使用的负载均衡器 MetalLB 需要此设置。

**虚拟机：**
-   在虚拟机管理程序设置中启用 CPU 直通，并将 CPU 模式设为 `host`。
-   启用嵌套虚拟化。<br>
    运行虚拟机和租户 Kubernetes 集群需要此功能。

关于不同场景下硬件要求的更详细说明，请参阅 [硬件要求](/docs/v1.7/install/hardware-requirements/)。
