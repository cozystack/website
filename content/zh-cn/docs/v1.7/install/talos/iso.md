---
title: 使用 ISO 安装 Talos Linux
linkTitle: ISO
description: 如何使用 ISO 安装 Talos Linux
weight: 20
aliases:
- /docs/v1.7/talos/installation/iso
- /docs/v1.7/talos/install/iso
- /docs/v1.7/operations/talos/installation/iso
source_digest: sha256:2411b3efe4a22840ff71b4f2b18c1f1c6a01bd28150868dc60943981f0e3985f
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何在裸金属服务器或虚拟机上安装 Talos Linux。
注意，Cozystack 提供自主构建的 Talos 镜像，这些镜像均经过测试，并针对运行 Cozystack 集群进行了优化。

## 安装步骤

1.  从[发布页面](https://github.com/cozystack/cozystack/releases/tag/{{< version-pin "cozystack_tag" >}})下载适用于 Cozystack {{< version-pin "cozystack_tag" >}} 的 Talos Linux ISO 镜像。

    ```bash
    wget https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/metal-amd64.iso
    ```

1.  挂载该 ISO 镜像并启动机器。

1.  按下 **<F3>** 并填写网络配置：

    ![面向私有云的 Cozystack](/img/talos-network-configuration.png)

## 后续步骤

安装完 Talos 后，请继续[安装并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。
