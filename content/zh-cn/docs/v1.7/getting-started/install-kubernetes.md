---
title: 2. 安装并引导 Kubernetes 集群
linkTitle: 2. 安装 Kubernetes
description: 使用 Talm CLI 引导一个可用于 Cozystack 的 Kubernetes 集群。
weight: 15
source_digest: sha256:d7bb9c5c10163b3f8812714efb6b2867958aa0101334674cea0604736968bdd3
l10n: mt
translation_review: auto-reviewed
---

## 目标

开始本步骤时，你已经准备好了[三个安装有 Talos Linux 的节点](/docs/v1.7/getting-started/install-talos/)。

完成本步骤后，你将拥有一个已安装、配置完毕且可随时部署 Cozystack 的 Kubernetes 集群。
你还将获取该集群的 `kubeconfig` 文件，并对集群完成基础检查。

## 安装 Kubernetes

使用 [Talm](/docs/v1.7/install/kubernetes/talm/) 安装并引导 Kubernetes 集群。Talm 是一款声明式 CLI 配置工具，内置面向 Cozystack 的现成配置预设。

{{% alert color="info" %}}
教程的这一部分正在改写中。
改写后将提供精简版的 Talm 安装步骤，省去主 Talm 指南中的额外选项与边缘场景说明。
{{% /alert %}}


## 下一步

继续 Cozystack 教程，[安装并配置 Cozystack](/docs/v1.7/getting-started/install-cozystack/)。

扩展任务：

-   访问 [github.com/cozystack/talm](https://github.com/cozystack/talm)，为其点个 Star！
