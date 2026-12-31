---
title: 构建自有平台（BYOP）
linkTitle: 构建自有平台
description: 如何通过仅安装所需组件来使用 Cozystack 构建自有平台
weight: 30
aliases:
- /docs/v1.7/use-cases/kubernetes-distribution
source_digest: sha256:2be74f2b8870d9cc0824274a781f069d2b6022d051333b0d0aa08251f25013fa
l10n: mt
translation_review: auto-reviewed
---

Cozystack 支持 BYOP（Build Your Own Platform，构建自有平台）模式——只从 Cozystack 包仓库中安装你需要的组件，而不必部署整套平台。

### 概述

Cozystack 提供了一套受 Linux 发行版包管理器启发的包管理系统。
Cozystack Operator 负责管理 `PackageSource` 和 `Package` 资源，而 `cozypkg` CLI 工具则提供交互式界面，用于列出可用包、解析依赖并按需选择安装。

该方式尤其适用于以下场景：

-   你已经拥有现有的 Kubernetes 集群，只需要其中的特定组件。
-   你的集群已经配置好网络和存储。
-   你希望完全自主掌控要安装哪些组件。

`cozystack-platform` 的 `default` 变体不会安装任何组件，而仅注册 `PackageSource`。
在此基础上，你可以使用 `cozypkg` 逐个安装网络、存储、Ingress、数据库 Operator 等独立包。

详细操作步骤请参阅 [BYOP 安装指南](/docs/v1.7/install/cozystack/kubernetes-distribution/)。

![使用 Cozystack 构建自有平台](/img/case-distribution.png)
