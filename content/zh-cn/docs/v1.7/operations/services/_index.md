---
title: 集群服务参考
linkTitle: 集群服务
description: 了解部署到租户中并为用户应用提供核心功能的中间件系统 Package。
weight: 35
source_digest: sha256:44c0fbd027abd36e0b4878021d2a3c0c9e87d7cf8dc46ec88185f8061db19148
l10n: mt
translation_review: auto-reviewed
---

## 监控

Cozystack 中的监控系统为系统级和租户级资源提供全面的可观测性。它在两个主要层级上运行：针对基础设施组件的系统级监控，以及针对用户应用和服务的租户级监控。

### 架构概览

- **系统级**：监控 Cozystack 核心组件、Kubernetes 集群及底层基础设施。
- **Tenant 级**：为每个租户提供隔离的监控栈，使其能够独立监控自身应用而互不干扰。

### 核心组件

- **VMAgent**：从各类数据源采集指标并转发至 VictoriaMetrics。
- **VMCluster**：用于存储和查询指标的 VictoriaMetrics 集群。
- **Grafana**：用于指标与日志可视化及仪表板展示的工具。
- **Alerta**：基于指标阈值触发通知的告警系统。

### 数据流

指标从各类 exporter（例如 node-exporter、kube-state-metrics）流向 VMAgent，随后由 VMAgent 写入 VMCluster。Grafana 查询 VMCluster 以进行可视化展示，Alerta 则处理来自 VMCluster 或其他来源的告警。

详细配置请参见[监控中心参考](/docs/v1.7/operations/services/monitoring/)。

Cozystack 包含多项集群服务。
这些服务通过租户设置进行部署，而非通过应用目录部署。

每个租户都可以拥有独立的集群服务副本，或复用父租户的服务。
有关服务共享机制的更多信息，请阅读 [Tenant 系统](/docs/v1.7/guides/tenants/#sharing-cluster-services)。
