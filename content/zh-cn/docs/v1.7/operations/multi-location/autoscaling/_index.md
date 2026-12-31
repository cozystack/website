---
title: 集群自动扩缩容
linkTitle: 自动扩缩容
description: 使用 Kubernetes Cluster Autoscaler 为 Cozystack 管理集群实现节点自动扩缩容。
weight: 20
source_digest: sha256:8ea6754caef4df168e646c3eaecf14ab74b57b26f7366994253b82a5f0124617
l10n: mt
translation_review: auto-reviewed
---

`cluster-autoscaler` 系统包可为 Cozystack 管理集群提供节点自动扩缩容能力。
它会持续监控处于 Pending 状态的 Pod，并根据实际需求自动置备或移除云端节点。

配置自动扩缩容之前，请先完成[网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)与[本地 CCM](/docs/v1.7/operations/multi-location/local-ccm/)的部署。

Cozystack 为不同云提供商提供了预配置变体：

- [Hetzner Cloud](/docs/v1.7/operations/multi-location/autoscaling/hetzner/)——使用 Hetzner Cloud 服务器进行扩缩容
- [Azure](/docs/v1.7/operations/multi-location/autoscaling/azure/)——使用 Azure 虚拟机规模集（VMSS）进行扩缩容

每种变体均作为独立的 Cozystack Package 部署，并附带对应云提供商的专属配置。
