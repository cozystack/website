---
title: 安装与配置 Cozystack
linkTitle: 3. 安装 Cozystack
description: 步骤 3：在 Kubernetes 集群上安装 Cozystack——作为开箱即用的平台或以 BYOP（构建自有平台）模式安装。
weight: 30
source_digest: sha256:6672892b1ee09b722c3813340a17eb8ff5a2172ed59d731c1138f919e6ea7583
l10n: mt
translation_review: auto-reviewed
---

部署 Cozystack 集群的**第三步**是在已安装并配置好的 Kubernetes 集群上安装 Cozystack。
此步骤的前置条件是已[安装 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。

根据你对所安装组件的控制需求，Cozystack 支持两种安装模式：

## 作为平台安装

将 Cozystack 作为开箱即用的平台进行安装，由系统自动管理所有组件。
只需选择一个[变体](/docs/v1.7/operations/configuration/variants/)（例如 `isp-full`），Cozystack 便会安装并配置所有必需组件——网络、存储、监控、控制台、各类 Operator 以及托管应用。

对于希望开箱即用、获得完整平台功能的大多数用户，这是推荐方案。

**[将 Cozystack 作为平台安装](/docs/v1.7/install/cozystack/platform/)**

## 构建自有平台（BYOP）

仅安装所需组件，借助 Cozystack 构建属于你自己的平台。
先使用 `default` 变体安装 Operator，该变体仅提供包仓库（PackageSource）。
随后使用 `cozypkg` 命令行工具按需选择安装单个包——网络、存储、Ingress、Operator 以及 Cozystack 仓库中提供的其他任意组件。

当你已有现成的 Kubernetes 集群及部分基础设施，或仅需使用 Cozystack 生态中的特定组件时，此方案尤为适用。

**[使用 Cozystack 构建自有平台](/docs/v1.7/install/cozystack/kubernetes-distribution/)**
