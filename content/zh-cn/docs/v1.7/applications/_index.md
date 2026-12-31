---
title: 托管应用：指南与参考
linkTitle: 托管应用
description: 了解如何在 Cozystack 中部署、配置、访问和备份托管应用。
weight: 45
aliases:
- /docs/v1.7/components
- /docs/v1.7/guides/applications
source_digest: sha256:20b10dd39f6d8040224bf7d4fcb5591d79d30f8819036a1c37bc6ad103b7db4c
l10n: mt
translation_review: auto-reviewed
---

## 可用的应用版本

Cozystack 通过两种互补的方式部署应用：

-   **Operator 托管的应用**——Cozystack 内置特定版本的 Kubernetes Operator，用于安装并持续调谐应用。
    通常情况下，Operator 默认会选择该应用最新的稳定版本之一。

-   **Chart 托管的应用**——当尚无成熟的 Operator 时，Cozystack 会打包上游（或自研）Helm Chart。
    Chart 锁定的 `appVersion` 会跟踪最新的上游稳定版本，确保部署安全且保持最新。
