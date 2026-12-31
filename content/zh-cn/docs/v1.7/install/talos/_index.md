---
title: 在裸金属服务器或虚拟机上安装 Talos Linux
linkTitle: 1. 安装 Talos
description: 第 1 步：在虚拟机或裸金属服务器上安装 Talos Linux，为引导 Cozystack 集群做好准备。
weight: 10
aliases:
- /docs/v1.7/talos/installation
- /docs/v1.7/talos/install
- /docs/v1.7/operations/talos/installation
- /docs/v1.7/operations/talos
source_digest: sha256:cca5a6296a58646eab0e8d252255bb444b8bb8a72107e3315924ca7fbcdf23a1
l10n: mt
translation_review: auto-reviewed
---

部署 Cozystack 集群的**第一步**是在你的裸金属服务器或虚拟机上安装 Talos Linux。
开始前请确保已准备好相应的虚拟机或裸金属服务器。
如需规划安装，请参阅[硬件要求](/docs/v1.7/install/hardware-requirements/)。

如果这是你首次安装 Cozystack，建议[从 Cozystack 教程开始](/docs/v1.7/getting-started/)。

## 安装方式

在裸金属服务器或虚拟机上安装 Talos 有多种方式，
各自具有不同的限制和最佳适用场景：

-   **推荐：** [使用 `boot-to-talos` 从其他 Linux 操作系统引导进入 Talos Linux](/docs/v1.7/install/talos/boot-to-talos/)——
    一种简洁的安装方式，完全在用户空间完成，除 Talos 镜像外不依赖任何外部组件。

    如果你刚接触 Talos，或者使用的是云服务提供商预装了操作系统的虚拟机，请选择此方式。
-   [使用运行在 Docker 容器中的临时 DHCP 和 PXE 服务器进行安装](/docs/v1.7/install/talos/pxe/)——
    需要一台额外的管理机，但可以同时为多台主机批量安装。
-   [使用 ISO 镜像安装](/docs/v1.7/install/talos/iso/)——最适合支持自动化 ISO 安装的系统。

## 后续步骤

-   安装完 Talos Linux 后，你将获得若干就绪节点，可进入下一步：
    [安装并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。
    
-   阅读 [Talos Linux 概览](/docs/v1.7/guides/talos/)，了解为何 Talos Linux 是 Cozystack 的理想操作系统选择
    以及它为平台带来的优势。
