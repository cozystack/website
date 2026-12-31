---
title: 使用 Cozystack 构建公有云
linkTitle: 公有云
description: 如何使用 Cozystack 构建公有云
weight: 10
aliases:
- /docs/v1.7/use-cases/public-cloud
source_digest: sha256:e8b357551df0df5ced05e56abe56c0c6329e5b36c77bacde567c7dc9f66aaeb6
l10n: mt
translation_review: auto-reviewed
---

你可以使用 Cozystack 作为公有云的后端引擎。

### 概述

Cozystack 将自身定位为用于构建公有云的框架。这里的关键词是“框架”。在此场景下需要明确：Cozystack 面向的是云服务提供商，而非最终用户。

尽管 Cozystack 提供了图形化界面，但当前的安全模型并不面向公网最终用户直接开放管理集群的访问权限。

相反，最终用户只获得自己专属 Kubernetes 集群的访问权限，并可在其中申请 LoadBalancer 和各类附加服务，而完全无法访问也不会感知到底层由 Cozystack 驱动的管理集群。

因此，要对接你现有的计费与业务系统，只需让系统连接管理 Kubernetes 集群并提交一份描述目标服务的 YAML 文件即可，其余工作均由 Cozystack 自动完成。

![用于公有云的 Cozystack](/img/case-public-cloud.png)
