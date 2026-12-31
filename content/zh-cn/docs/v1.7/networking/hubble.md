---
title: 启用 Hubble 实现网络可观测性
linkTitle: Hubble
description: 开启 Cilium 的 Hubble 可观测性栈，并通过 Cozystack 预置的平台 Grafana 仪表板查看流、DNS 和七层（L7）指标。
weight: 50
source_digest: sha256:0e515f16ab1de687829ab31ae4e8074439f1aae90efbcb77e5ae0280d2bb3d41
l10n: mt
translation_review: auto-reviewed
---

Hubble 是构建在 Cilium 之上的网络与安全可观测性层。它为集群中服务间的通信和行为提供可视化能力，包括流日志、DNS 查询和七层（L7）请求指标。

为了降低资源消耗，Hubble 在 Cozystack 中**默认禁用**。本文介绍如何启用 Hubble 并查看观测结果。有关 Hubble 在数据平面中的位置，请参阅[网络架构](/docs/v1.7/networking/architecture/#observability-with-hubble)。

## 前置条件

- 运行 Cilium 作为 CNI 的 Cozystack 集群（默认配置）。
- 已部署[监控](/docs/v1.7/operations/services/monitoring/)中心，用于访问 Grafana 及存储指标。

## 启用 Hubble

在 Cilium 配置中启用 Hubble、Relay 和 UI，并开启需要导出的指标：

```yaml
cilium:
  hubble:
    enabled: true
    relay:
      enabled: true
    ui:
      enabled: true
    metrics:
      enabled:
        - dns
        - drop
        - tcp
        - flow
        - port-distribution
        - icmp
        - httpV2:exemplars=true;labelsContext=source_ip,source_namespace,source_workload,destination_ip,destination_namespace,destination_workload,traffic_direction
```

`metrics.enabled` 列表是下文仪表板正常工作的前提——缺少该配置时，Hubble 虽能运行，但不会向 Grafana 导出任何可供绘制的数据。尤其要注意保留 `httpV2` 条目中的 `labelsContext`，因为 L7 HTTP 仪表板会按源和目标工作负载分组统计，缺少这些标签将无法展示。

### 组件说明

启用 Hubble 会启动以下组件：

- **Hubble Relay**——汇聚来自所有 Cilium 代理的流数据。
- **Hubble UI**——用于探索网络流量的 Web 界面。
- **Hubble Metrics**——用于网络可观测性的 Prometheus 指标。

## Grafana 仪表板

Cozystack 预置了四个 Hubble 仪表板，位于平台 Grafana 的 `hubble` 文件夹中：

| 仪表板 | 说明 |
|-----------|-------------|
| **Overview** | 常规 Hubble 指标，包含处理统计信息 |
| **DNS Namespace** | 按命名空间统计的 DNS 查询与响应指标 |
| **L7 HTTP Metrics** | 按工作负载统计的 HTTP 七层（L7）指标 |
| **Network Overview** | 按命名空间汇总的网络流量概览 |

这些属于基础设施级仪表板，因此仅会下发到平台级监控发布（位于 `tenant-root` 或 `cozy-monitoring`）。租户自身的 Grafana 不会包含这些仪表板，租户只能看到自己的应用仪表板。

要查看这些仪表板，请通过监控中心打开 Grafana，在仪表板浏览器中进入 `hubble` 文件夹并选择相应仪表板。

## 指标列表

Hubble 暴露以下指标，均可在 Grafana 中直接查询：

- `hubble_flows_processed_total`——已处理的流总数
- `hubble_dns_queries_total`——按类型统计的 DNS 查询数
- `hubble_dns_responses_total`——按状态统计的 DNS 响应数
- `hubble_drop_total`——按原因统计的丢包数
- `hubble_tcp_flags_total`——按标志位统计的 TCP 连接数
- `hubble_http_requests_total`——按方法和状态统计的 HTTP 请求数

## 故障排查

检查 Relay 和 UI 是否正常运行：

```bash
kubectl get pods -n cozy-cilium -l k8s-app=hubble-relay
kubectl get pods -n cozy-cilium -l k8s-app=hubble-ui
```

验证指标端点是否正常提供服务：

```bash
kubectl port-forward -n cozy-cilium svc/hubble-metrics 9965:9965
curl http://localhost:9965/metrics
```

确认抓取目标是否存在——如果上述端点有数据返回但仪表板为空，通常就是缺少此项：

```bash
kubectl get servicemonitor -n cozy-cilium
```
