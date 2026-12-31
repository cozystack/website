---
title: 自定义指标采集
linkTitle: 自定义指标
description: 使用 VMServiceScrape 和 VMPodScrape 将你自己的 Prometheus exporter 接入 Cozystack 租户监控栈。
weight: 15
source_digest: sha256:36b0b39ddd9745d6c52533edbebd3a5d956c76f856f6196a79dff0c99a04bb8e
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 租户监控支持从你的自有应用和 exporter 中抓取自定义指标。租户 VMAgent 通过 Kubernetes 命名空间标签发现抓取目标，使你能够接入任何暴露了兼容 Prometheus 的 `/metrics` 端点的应用。

本指南介绍如何创建 `VMServiceScrape` 和 `VMPodScrape` 资源，使租户 VMAgent 采集你的自定义指标并在 Grafana 中展示。

## 前置条件

- 已为你的租户启用监控（参见[监控设置](/docs/v1.7/operations/services/monitoring/setup/)）
- 你的应用或 exporter 已部署并暴露了兼容 Prometheus 的 `/metrics` 端点
- 具备集群的 `kubectl` 访问权限

## 使用 VMServiceScrape

`VMServiceScrape` 指示租户 VMAgent 从 Kubernetes Service 背后的端点抓取指标。

### 示例

假设在命名空间 `my-app-ns` 中有一个名为 `my-app` 的 Service，在端口 `metrics` 的 `/metrics` 路径上暴露指标：

```yaml
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMServiceScrape
metadata:
  name: my-app-metrics
  namespace: my-app-ns
spec:
  selector:
    matchLabels:
      app: my-app
  endpoints:
    - port: metrics
      path: /metrics
      interval: 30s
```

应用该资源：

```bash
kubectl apply --filename vmservicescrape.yaml --namespace my-app-ns
```

### 关键字段

| 字段 | 说明 |
| --- | --- |
| `spec.selector.matchLabels` | 用于查找目标 Service 的标签选择器 |
| `spec.endpoints[].port` | 目标 Service 上要抓取的命名端口 |
| `spec.endpoints[].path` | 指标的 HTTP 路径（默认：`/metrics`） |
| `spec.endpoints[].interval` | 抓取间隔（默认继承自 VMAgent，通常为 `30s`） |

## 使用 VMPodScrape

`VMPodScrape` 直接从 Pod 抓取指标，无需 Service。这适用于 sidecar exporter 或没有对应 Service 的应用。

### 示例

假设有带有标签 `app: my-worker` 的 Pod，在端口 `9090` 的 `/metrics` 路径上暴露指标：

```yaml
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMPodScrape
metadata:
  name: my-worker-metrics
  namespace: my-app-ns
spec:
  selector:
    matchLabels:
      app: my-worker
  podMetricsEndpoints:
    - port: "9090"
      path: /metrics
```

应用该资源：

```bash
kubectl apply --filename vmpodscrape.yaml --namespace my-app-ns
```

### 关键字段

| 字段 | 说明 |
| --- | --- |
| `spec.selector.matchLabels` | 用于查找目标 Pod 的标签选择器 |
| `spec.podMetricsEndpoints[].port` | Pod 上要抓取的端口名称或端口号 |
| `spec.podMetricsEndpoints[].path` | 指标的 HTTP 路径（默认：`/metrics`） |

## 验证指标采集

创建 `VMServiceScrape` 或 `VMPodScrape` 后，验证租户 VMAgent 是否正在抓取目标。

### 检查 VMAgent 目标

列出租户命名空间中的 VMAgent Pod 并打开目标页面：

```bash
kubectl get pods --namespace <tenant-namespace> --selector app.kubernetes.io/name=vmagent
```

端口转发至 VMAgent UI 以查看活跃目标：

```bash
kubectl port-forward --namespace <tenant-namespace> service/vmagent-vmagent 8429:8429
```

然后在浏览器中打开 `http://localhost:8429/targets`。新建的抓取目标应出现在列表中，状态为 `UP`。

### 在 Grafana 中查询指标

1. 打开 `https://grafana.<tenant-host>` 访问 Grafana
2. 进入 **Explore**
3. 选择 **VictoriaMetrics** 数据源
4. 运行 PromQL 查询以检索自定义指标，例如：

   ```promql
   up{job="my-app-ns/my-app-metrics"}
   ```

返回结果为 `1` 表示目标正在被成功抓取。

## 故障排查

- **目标未出现在 VMAgent 中**：确认命名空间带有 `namespace.cozystack.io/monitoring: <tenant-namespace>` 标签，并且 `VMServiceScrape` / `VMPodScrape` 创建在该命名空间内
- **目标状态显示为 DOWN**：检查应用是否正常运行，以及所配置端口和路径上的指标端点是否可达
- **Grafana 中没有指标**：查看 VMAgent 日志，确认其正向正确的 VMCluster 写入数据：

  ```bash
  kubectl logs --namespace <tenant-namespace> --selector app.kubernetes.io/name=vmagent
  ```
