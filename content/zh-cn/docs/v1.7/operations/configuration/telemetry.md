---
title: 遥测
linkTitle: 遥测
description: Cozystack 遥测说明
weight: 60
aliases:
- /docs/v1.7/telemetry
- /docs/v1.7/operations/telemetry
source_digest: sha256:e3c0917581bac83e63d85446a017da137aea51dc549a700c54ce1d749ce947ae
l10n: mt
translation_review: auto-reviewed
---

本文档介绍 Cozystack 项目中的遥测（Telemetry）功能，详细说明数据收集的原因、收集的数据类型、数据处理规范以及退出（禁用）遥测的方法。

## 为什么收集遥测数据

作为一个开源项目，Cozystack 依赖社区反馈和使用洞察不断成长。遥测数据使维护者能够了解 Cozystack 在真实环境中的使用情况，从而指导功能优先级排序、测试策略制定、缺陷修复以及项目的整体演进。如果没有遥测，决策只能依赖猜测或有限反馈，这可能会拖慢改进周期或引入与用户需求不符的功能。遥测确保开发方向始终由真实使用模式和社区需求驱动，从而打造更健壮、更以用户为中心的平台。

## 收集哪些数据以及如何收集

Cozystack 致力于遵守 [LF 遥测数据政策](https://www.linuxfoundation.org/legal/telemetry-data-policy)，坚持尊重用户隐私与透明度的负责任数据收集实践。

我们只收集有关 Cozystack 组件的非个人使用指标，不收集任何个人用户信息。具体收集的信息包括集群基础设施（节点、存储、网络）、已安装的包以及应用实例。这些数据有助于我们了解各类部署中的常见配置与使用趋势。

遥测数据由以下两个组件收集：
- **cozystack-operator**——收集集群级指标（节点、存储、包）
- **cozystack-controller**——收集应用级指标（已部署的应用实例）

如需详细了解收集的具体数据，可以查阅遥测实现源码：
- [遥测客户端](https://github.com/cozystack/cozystack/tree/main/internal/telemetry)
- [遥测服务端](https://github.com/cozystack/cozystack-telemetry-server/)

### 遥测负载示例

以下是 Cozystack 中典型的遥测负载示例。

**来自 cozystack-operator**（集群基础设施）：

```prometheus
cozy_cluster_info{cozystack_version="v1.0.0",kubernetes_version="v1.31.4"} 1
cozy_nodes_count{os="linux (Talos (v1.8.4))",kernel="6.6.64-talos"} 3
cozy_cluster_capacity{resource="cpu"} 168
cozy_cluster_capacity{resource="memory"} 811020009472
cozy_cluster_capacity{resource="nvidia.com/TU104GL_TESLA_T4"} 3
cozy_loadbalancers_count 1
cozy_pvs_count{driver="linstor.csi.linbit.com",size="5Gi"} 7
cozy_pvs_count{driver="linstor.csi.linbit.com",size="10Gi"} 6
cozy_package_info{name="cozystack.core",variant="default"} 1
cozy_package_info{name="cozystack.storage",variant="linstor"} 1
cozy_package_info{name="cozystack.monitoring",variant="default"} 1
```

**来自 cozystack-controller**（应用实例）：

```prometheus
cozy_application_count{kind="Tenant"} 2
cozy_application_count{kind="Postgres"} 5
cozy_application_count{kind="Redis"} 3
cozy_application_count{kind="Kubernetes"} 2
cozy_application_count{kind="VirtualMachine"} 0
```

数据由 Cozystack 内部运行的组件定期汇总并传输至我们的安全后端。遥测系统会对数据进行匿名化、聚合和安全存储，并采取严格的访问控制以保护用户隐私。

## 退出遥测

我们尊重你的隐私以及对遥测的选择权。如果你不希望参与遥测数据收集，Cozystack 提供了简单的退出方式。

退出步骤：

由于遥测由上述两个组件发送，而它们分别由两个不同的 Chart 安装，因此退出需要分两步完成。仅执行第一步会让 `cozystack-controller` 继续上报应用计数。

**1. Operator**（属于 `cozy-installer` 发布的一部分）：

```bash
helm upgrade cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --namespace cozy-system \
  --version X.Y.Z \
  --set cozystackOperator.disableTelemetry=true
```

请将 `X.Y.Z` 替换为你当前安装的 Cozystack 版本。

{{< reuse-values-warning >}}

**2. Controller**（由平台部署）。在平台 Package 中设置 `telemetry.disabled` 并应用：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  components:
    platform:
      values:
        telemetry:
          disabled: true
```

如需日后重新启用遥测，使用 `disableTelemetry=false` 运行相同命令，并将 `telemetry.disabled` 设为 `false`。

## 总结

Cozystack 的遥测功能旨在支持数据驱动的开发流程，及时响应社区需求并持续改进。无论你选择参与还是退出，都在帮助塑造 Cozystack 的未来，使其成为对所有人都更高效、更贴近用户需求的平台。
