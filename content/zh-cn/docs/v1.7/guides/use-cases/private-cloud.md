---
title: 使用 Cozystack 构建私有云
linkTitle: 私有云
description: 如何使用 Cozystack 构建私有云
weight: 20
aliases:
- /docs/v1.7/use-cases/private-cloud
source_digest: sha256:a5af13476b3bdf9d6b0779a067453935ca7c69a9253e9fb97f0ce1058a9633c1
l10n: mt
translation_review: auto-reviewed
---

你可以使用 Cozystack 作为底座，构建由基础设施即代码（Infrastructure as Code）驱动的私有云。

### 概述

典型使用场景之一是在公司内部搭建自助服务门户，让内部用户按需申请所需的服务或托管数据库。

你可以落地最佳实践的 GitOps 工作流：用户只需向基础设施 Git 仓库提交一份简单配置，就能按需拉起自己的 Kubernetes 集群和数据库。

得益于标准化的应用部署方式，你还可以直接借助标准 Helm chart 的能力持续扩展平台功能。

![用于私有云的 Cozystack](/img/case-private-cloud.png)
