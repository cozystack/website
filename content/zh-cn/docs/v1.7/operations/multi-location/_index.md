---
title: 多地域集群
linkTitle: 多地域部署
description: 使用 Kilo WireGuard 网格、云端自动扩缩容和本地云控制器管理器，将 Cozystack 管理集群扩展至多个物理位置。
weight: 40
source_digest: sha256:6a8cd9bc8ffcd591e52459871872e4622fb3ea85dd789352cf9354d14e1343e4
l10n: mt
translation_review: auto-reviewed
---

本节介绍如何使用 WireGuard 网格网络，将 Cozystack 管理集群扩展至多个物理位置（如本地机房 + 公有云、多云等）。

整套方案由三个组件构成：

- [网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)——采用 Cilium IPIP 封装的 Kilo WireGuard 网格
- [本地 CCM](/docs/v1.7/operations/multi-location/local-ccm/)——负责节点 IP 探测与生命周期管理的云控制器管理器
- [集群自动扩缩容](/docs/v1.7/operations/multi-location/autoscaling/)——在云提供商环境中自动置备节点
