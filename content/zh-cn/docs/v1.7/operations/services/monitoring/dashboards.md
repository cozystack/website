---
title: 监控仪表板
linkTitle: 仪表板
description: 了解如何在 Grafana 中可视化指标并创建自定义仪表板，以监控 Cozystack 集群和应用。
weight: 10
source_digest: sha256:7e414183d49ee1c8887ecaf0acf86d4af30f7b5cd831205af9a0ef9c7c1e167f
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 集成了 Grafana 作为主要的可视化工具，用于展示由 VictoriaMetrics（VM）采集的监控指标。本节介绍如何访问预置仪表板、创建自定义可视化图表以及集成外部数据源，为你的 Cozystack 集群和应用提供全面的可观测性。

## 访问 Grafana

按以下步骤访问 Grafana 并浏览仪表板：

1. 访问 Grafana 地址：`https://grafana.<tenant-domain>`，其中 `<tenant-domain>` 是你的租户域名。
2. 使用租户凭据登录（OIDC 或基于令牌的身份认证）。
3. 登录后，即可在“Dashboards”页面中浏览预配置仪表板。

有关初始安装与配置详情，请参考[监控设置](/docs/v1.7/operations/services/monitoring/setup/)。

## 预置仪表板

Cozystack 在 Grafana 中提供了一组预配置仪表板，通过监控栈自动部署和更新。这些仪表板定义在 `packages/extra/monitoring/dashboards.list` 文件中，开箱即可洞察系统和应用性能。

### 集群基础设施仪表板

- **Kubernetes 集群概览（Kubernetes Cluster Overview）**：提供整个 Kubernetes 集群的宏观视图，包括节点状态、Pod 健康状况、集群范围的 CPU/内存/磁盘利用率以及 API 服务器性能。适用于快速健康检查和定位集群资源瓶颈。
- **节点指标（Node Metrics）**：详尽的逐节点指标，如 CPU 使用率、内存消耗、磁盘 I/O、网络流量和系统负载。包含单节点面板和汇总视图，非常适合排查单节点故障。
- **ETCD 指标（ETCD Metrics）**：监控 ETCD 集群健康状态，包括延迟、存储使用量、Leader 选举和数据库操作，对于保障 Kubernetes 控制平面数据的可靠性至关重要。
- **存储指标（Storage Metrics）**：洞察 Linstor 和 SeaweedFS 等存储组件，涵盖卷使用率、I/O 操作、副本复制状态和性能指标，有助于管理存储资源和排查存储相关问题。

### 应用与服务仪表板

- **Tenant 应用（Tenant Applications）**：面向用户部署应用的可定制仪表板，展示请求速率、错误率、响应时间和吞吐量等指标。支持运行在租户命名空间中的 Web 服务、API 和微服务等应用。
- **服务网格（Service Mesh）**：涵盖网络组件的指标，包括 Ingress 控制器（例如 NGINX、Traefik）、负载均衡器和服务网格代理，覆盖流量模式、延迟、错误率和连接健康状况。
- **数据库指标（Database Metrics）**：面向 PostgreSQL、MySQL、Redis 等受支持数据库的专用仪表板，包含查询性能、连接数、缓存命中率和存储指标。例如 PostgreSQL 仪表板会展示活跃连接数、慢查询和复制状态。

这些仪表板会随新版本定期更新。如需查看截图和视觉示例，可浏览 [Cozystack 博客](https://cozystack.io/blog/)中包含仪表板预览的发布说明。

## 创建自定义仪表板

如果预置仪表板无法满足需求，可以在 Grafana 中创建自定义仪表板，以可视化特定指标或汇总多数据源信息。

### 创建自定义仪表板的步骤

1. **访问 Grafana**：使用租户凭据登录 Grafana。
2. **新建仪表板**：点击侧边栏的“+”图标，选择“Dashboard”。
3. **添加面板**：点击“Add new panel”创建可视化图表，选择合适的面板类型并配置数据源。
4. **配置查询**：使用 MetricsQL（VictoriaMetrics 查询语言）拉取并转换数据。
5. **自定义布局**：排列面板、设置时间范围，并添加注解或变量以增强交互性。
6. **保存与共享**：保存仪表板、配置权限，并可按需导出以便复用。


### 查询示例

以下为自定义面板常用的 MetricsQL 查询示例：

- **Pod CPU 使用率**：
  ```promql
  rate(container_cpu_usage_seconds_total{pod=~"$pod"}[5m])
  ```
  展示所选 Pod 随时间变化的 CPU 使用速率。

- **内存使用百分比**：
  ```promql
  (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100
  ```
  以百分比形式展示节点的内存利用率。

- **网络流量**：
  ```promql
  rate(node_network_receive_bytes_total[5m]) + rate(node_network_transmit_bytes_total[5m])
  ```
  监控入站和出站网络流量。

- **应用响应时间**：
  ```promql
  histogram_quantile(0.95, rate(http_request_duration_seconds_bucket{job="my-app"}[5m]))
  ```
  计算应用的 P95 响应时间。

### 面板类型与最佳实践

- **时间序列（Time Series / Graph）**：适合展示随时间变化的趋势，如 CPU 使用率或请求速率，常用于历史数据可视化。
- **单值统计（Stat）**：展示单一数值，如当前 CPU 百分比或总请求数，适合一目了然的关键指标。
- **表格（Table）**：以表格形式呈现数据，如排名靠前的进程或告警汇总，适合详细列表展示。
- **热力图（Heatmap）**：可视化分布密度，例如各时间区间内的错误率，便于发现规律。
- **仪表盘（Gauge）**：在量程范围内展示数值，例如磁盘使用百分比。

创建面板时建议注意：
- 使用合适的时间范围与刷新间隔。
- 直接在面板中配置阈值和告警，实现主动监控。
- 善用变量实现动态筛选（例如按命名空间或 Pod 名称过滤）。

更多高级查询与函数，请参考 [VictoriaMetrics MetricsQL 文档](https://docs.victoriametrics.com/MetricsQL.html)。

## 集成外部数据源

Cozystack 支持与外部监控系统集成，以实现集中化的可观测性。

### 添加外部 Prometheus

按以下步骤集成外部 Prometheus 实例：

1. 在 Grafana 中依次进入“Configuration”>“Data Sources”>“Add data source”。
2. 选择“Prometheus”作为数据源类型。
3. 填写外部 Prometheus 的 URL、认证信息（如需）和抓取间隔。
4. 测试连接并保存。
5. 在仪表板中使用 PromQL 查询外部数据。

### 自定义应用指标

对于暴露自定义指标的应用：

- 确保应用以 Prometheus 格式暴露指标（例如通过 `/metrics` 端点）。
- 更新监控配置，使 Cozystack 中的 VMAgent 抓取这些端点。
- 指标将被摄入 VM 并可在 Grafana 中查询。

请遵循 Prometheus 的[指标命名规范](https://prometheus.io/docs/practices/naming/)以确保兼容性。配置示例请参见[监控中心参考](/docs/v1.7/operations/services/monitoring/)。

### Grafana 数据源集成架构

下图展示了外部数据源如何集成至 Grafana 以实现集中监控。

```mermaid
graph TD
    A[VictoriaMetrics<br/>VM Data Source<br/>MetricsQL Queries] --> B[Grafana]
    C[VLogs<br/>Log Data Source<br/>Log Queries] --> B
    D[External Prometheus<br/>PromQL Queries] --> B
    E[Custom Application Metrics<br/>Prometheus Format] --> B
    B --> F[Dashboards<br/>Pre-built and Custom]
    F --> G[Visualization<br/>Metrics + Logs Correlation]
```

## 数据源配置

Cozystack 中的 Grafana 已预配置了优化后的数据源，开箱即可无缝集成。

### VictoriaMetrics（VM）数据源

- **类型**：兼容 Prometheus（MetricsQL）。
- **URL**：租户命名空间内的内部 VM 集群端点。
- **认证**：通过服务账号令牌自动完成。
- **用途**：时序指标的主要来源，支持高性能查询和聚合。

### VLogs 数据源

- **类型**：用于日志查询的自定义插件。
- **用途**：实现日志可视化及与指标的关联分析。
- **配置**：自动为租户专属的日志流完成设置。
- **用途**：在仪表板中添加日志面板以结合指标和日志，例如用于排查应用故障。

如需修改数据源设置，可访问 Grafana 管理面板（需管理员权限）或通过 Cozystack API 更新监控配置。详细参数请参考[监控中心参考](/docs/v1.7/operations/services/monitoring/)。
