---
title: 安装与配置 Kubernetes 集群
linkTitle: 2. 安装 Kubernetes
description: 第 2 步：安装并配置可用于部署 Cozystack 的 Kubernetes 集群。
weight: 20
aliases:
- /docs/v1.7/operations/talos/configuration
- /docs/v1.7/talos/bootstrap
- /docs/v1.7/talos/configuration
source_digest: sha256:4de4cf864ccdf93d13d72724c93b37f68aa2f3611818f246f7092dd3185830a2
l10n: mt
translation_review: auto-reviewed
---


部署 Cozystack 集群的**第二步**是安装并配置 Kubernetes 集群。
完成此步骤后，你将获得一个已完成安装和配置、可直接安装 Cozystack 的 Kubernetes 集群。

如果这是你首次安装 Cozystack，请[从 Cozystack 教程开始](/docs/v1.7/getting-started/)。

## 安装选项

### Talos Linux（推荐）

对于生产环境部署，Cozystack 推荐使用 [Talos Linux](/docs/v1.7/guides/talos/) 作为底层操作系统。
使用以下方法的前置条件是已[安装 Talos Linux](/docs/v1.7/install/talos/)。

有多种方法可以配置 Talos 节点并引导（bootstrap）Kubernetes 集群：

-   **推荐**：[使用 Talm](/docs/v1.7/install/kubernetes/talm/)，这是一款声明式 CLI 工具，内置适用于 Cozystack 的预设，并在底层充分利用 Talos API 的能力。
-   [使用 `talos-bootstrap`](/docs/v1.7/install/kubernetes/talos-bootstrap/)，一款用于在 Talos OS 上引导 Kubernetes 集群的交互式脚本。
-   [使用 talosctl](/docs/v1.7/install/kubernetes/talosctl/)，用于管理 Talos 的专用命令行工具。
-   可以通过 Talm 或 talosctl 进行[离线安装](/docs/v1.7/install/kubernetes/air-gapped/)。

### 通用 Kubernetes

Cozystack 也可以部署在其他 Kubernetes 发行版上：

-   [通用 Kubernetes](/docs/v1.7/install/kubernetes/generic/)——在 k3s、kubeadm、RKE2 或其他发行版上部署 Cozystack。

如果在安装过程中遇到问题，请参考[故障排查章节](/docs/v1.7/install/kubernetes/troubleshooting/)。

## 后续步骤

-   安装并配置好 Kubernetes 集群后，即可[安装并配置 Cozystack](/docs/v1.7/install/cozystack/)。
