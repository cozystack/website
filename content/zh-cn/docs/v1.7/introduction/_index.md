---
title: Cozystack 简介
linkTitle: 简介
description: 了解 Cozystack 是什么以及你可以用它构建什么。
weight: 9
source_digest: sha256:a82134bfd9e39231ec2e6639a2ecabf5bfcc5134e865d02ec20366b39bfd45d8
l10n: mt
translation_review: auto-reviewed
---

## 什么是 Cozystack

Cozystack 是一个基于 Kubernetes 构建私有云环境的框架。
单家企业可以用它运行自己的[私有云](/docs/v1.7/guides/use-cases/private-cloud/)，服务提供商也可以用它为多个客户提供[平台即服务（PaaS）](/docs/v1.7/guides/use-cases/public-cloud/)。

Cozystack 覆盖了开发团队最核心的需求：

-   用于开发和生产环境运行应用的 [Kubernetes 集群](/docs/v1.7/cozystack-api/)
-   标准化的[托管应用](/docs/v1.7/applications/)：数据库、消息队列、缓存等
-   [虚拟机](/docs/v1.7/virtualization/)
-   可靠的分布式存储

[Cozystack 平台技术栈](/docs/v1.7/guides/platform-stack/)集成了通常需要在 Kubernetes 集群中单独安装的各类可靠组件。
在这里，它们经过统一打包和兼容性测试，可以无缝协同工作。
平台还内置了虚拟化能力，无需额外硬件——虚拟机直接运行在 Kubernetes 内部。

另一项核心能力是[租户系统](/docs/v1.7/guides/concepts/#tenant)。
它允许你在同一套硬件上，将单个开发者、团队甚至整个公司隔离在各自功能完备的独立空间中。

## 核心特性

### 多用户、多租户（Multi-Tenant）与内置 SSO

Cozystack 专为多团队、多部门乃至多公司共用而设计。
传统上为每个团队分配一个独立命名空间的做法往往局限性太大：
团队可能需要多个包含相同命名空间名称的环境，或者缺少管理自身访问控制模型所需的根权限。

Cozystack 的[租户系统](/docs/v1.7/guides/concepts/#tenant)通过让用户一键部署 Kubernetes-in-Kubernetes 环境解决了这些问题。
嵌套 Kubernetes 集群的用户拥有完全的访问和控制权限。
配额系统在保证硬件高效利用的同时实现资源隔离，避免“吵闹邻居（noisy neighbor）”问题。
平台用户还可以为每个租户生成详细的资源用量报告。

Cozystack 中的[单点登录系统](/docs/v1.7/operations/oidc/)由 Keycloak 驱动。
无论是根租户还是嵌套租户的 Kubernetes API，均开箱支持 SSO。

### 副本复制存储系统

并非所有企业都能负担专用的硬件 SAN 或 NAS 设备。
Cozystack 内置可靠的分布式存储系统，支持创建具备容灾能力的副本复制卷，甚至支持跨多个数据中心复制卷。

### 虚拟化系统

通常情况下，你不得不在虚拟化和容器化之间二选一。
Cozystack 将两者融合在同一平台中，无需单独维护一套虚拟化基础设施。
在 Cozystack 中，[虚拟机](/docs/v1.7/virtualization/)直接运行在 Kubernetes 内，并从同一个 Kubernetes 资源池中消费 CPU、内存、GPU 和存储。

### 无额外虚拟化开销的托管数据库

即便 Linux-on-Linux 虚拟化效率很高，仍会带来一定的性能开销。
Cozystack 通过直接在宿主机硬件上的容器中运行[托管数据库](/docs/v1.7/applications/)来避免这一开销。
你可以在有限的硬件上快速拉起多个具备独立 IP 地址的高可用数据库，同时每个数据库都能直接访问 CPU 和存储资源。

### 丰富的 Kubernetes 生态

目前我们尚未发现有其他 Kubernetes 发行版内置了比 Cozystack 更多样的基础设施组件（如果你发现了，欢迎发链接告诉我们！）。
你无需手动安装各类组件和控制器，只需选择适合自身需求的 [Cozystack 变体](/docs/v1.7/operations/configuration/variants/)即可。
所有组件均经过预配置和兼容性测试，并随 Cozystack 框架同步更新。
