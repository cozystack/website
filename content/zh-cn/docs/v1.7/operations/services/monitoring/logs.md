---
title: 监控日志
linkTitle: 日志
description: 了解如何在 Cozystack 中使用 Fluent Bit 和 VictoriaLogs 采集、存储、检索和分析日志，实现全面的可观测性。
weight: 11
source_digest: sha256:ce25d9fb5ee58bc5fd835ae1fd90955fda33a3b1f674b23b02f3d46d7ff92517
l10n: mt
translation_review: auto-reviewed
---

## 采集与存储日志

Cozystack 使用 Fluent Bit 采集日志，使用 VictoriaLogs 存储和查询日志。日志从集群内的各类来源采集，并存储在按租户配置的专用日志存储实例中。

### 配置日志存储

日志存储通过监控中心参数进行配置。每个租户可以拥有多个日志存储实例，并自定义保留周期与存储容量。

| 参数 | 说明 | 类型 | 默认值 |
|-----------|-------------|------|---------|
| `logsStorages` | 日志存储配置数组 | `[]object` | `[]` |
| `logsStorages[i].name` | 存储实例名称 | `string` | `""` |
| `logsStorages[i].retentionPeriod` | 日志保留周期（例如 `"30d"`） | `string` | `"1"` |
| `logsStorages[i].storage` | 持久卷大小 | `string` | `"10Gi"` |
| `logsStorages[i].storageClassName` | 数据持久化使用的 StorageClass | `string` | `"replicated"` |

详细配置选项请参见[监控中心参考](/docs/v1.7/operations/services/monitoring/)。

### Fluent Bit 输入与输出

Fluent Bit 默认从以下来源采集日志：

- **Kubernetes Pod**：所有命名空间的容器日志
- **系统日志**：节点级日志和系统服务日志
- **应用日志**：通过 sidecar 容器提供的自定义日志源

#### Fluent Bit 输入配置示例

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: fluent-bit-config
data:
  fluent-bit.conf: |
    [INPUT]
        Name              tail
        Path              /var/log/containers/*.log
        Parser            docker
        Tag               kube.*
        Refresh_Interval  5

    [OUTPUT]
        Name  vlogs
        Match kube.*
        Host  vlogs-cluster
        Port  9428
```

日志会被转发到 VictoriaLogs 进行存储和索引。输出插件会为日志补充 Pod 名称、命名空间和时间戳等元数据。

## 日志架构

下图展示了 Cozystack 的日志架构，说明日志如何从各类来源流向存储和可视化工具。

```mermaid
graph TD
    A[Kubernetes Pods] --> B[Fluent Bit]
    C[System Logs] --> B
    D[Application Logs] --> B
    B --> E[VictoriaLogs]
    E --> F[Grafana]
    F --> G[Log Analysis and Dashboards]
```

## 检索与分析日志

VictoriaLogs（VLogs）为已存储日志提供强大的查询能力。可通过 Grafana 访问 VLogs，或直接通过 API 进行高级日志分析。

### 使用 VictoriaLogs

- **查询语言**：使用 VLogs 查询语法按字段、时间范围和模式筛选日志。
- **与 Grafana 集成**：在仪表板中将日志与指标并排可视化展示。

#### VLogs 查询示例

搜索来自特定 Pod 的错误日志：

```text
_level:ERROR AND kubernetes_pod_name: "my-app-pod"
```

### 过滤器与元数据

Cozystack 中的日志包含丰富的元数据以便高效过滤：

- **Pod 元数据**：`kubernetes_pod_name`、`kubernetes_namespace_name`、`kubernetes_container_name`
- **Tenant**：`tenant` ——标识日志所属租户
- **日志级别**：`_level`（INFO、WARN、ERROR 等）
- **时间戳**：自动解析时间戳
- **自定义标签**：采集过程中附加的应用专属标签

#### 高级过滤

使用复合查询关联日志：

```text
kubernetes_namespace_name: "kube-system" AND _level: "WARN" AND _msg: *timeout*
```

有关 VLogs 查询的更多信息，请参考 [VictoriaLogs 文档](https://docs.victoriametrics.com/victorialogs/)。

## 查看 Tenant Kubernetes 集群日志

在[租户 Kubernetes 集群](/docs/v1.7/kubernetes/)中运行工作负载时，其日志会被采集并转发到父租户的 VictoriaLogs 实例中。随后可以在 Grafana 中通过特定标签过滤器查询这些日志。

### 前置条件

在租户 Kubernetes 集群上启用 `monitoringAgents` 插件。该插件会在集群内部署代理，负责采集日志并转发至 VictoriaLogs。

在 Cozystack 控制台的 Kubernetes 应用参数中设置 `addons.monitoringAgents.enabled: true`，或以编程方式应用：

```yaml
addons:
  monitoringAgents:
    enabled: true
```

详见[托管 Kubernetes 参数](/docs/v1.7/kubernetes/#cluster-addons)。

### 日志标签

来自租户 Kubernetes 集群的日志会附加以下标签：

| 标签 | 说明 | 示例 |
| --- | --- | --- |
| `tenant` | Tenant 标识符（格式：`tenant-<name>`） | `tenant-workload` |
| `kubernetes_namespace_name` | 租户 Kubernetes 集群内的命名空间 | `default` |
| `kubernetes_pod_name` | Pod 名称 | `my-app-6b7b8c9b89-ccqgf` |
| `kubernetes_container_name` | Pod 内的容器名称 | `my-app` |

### 在 Grafana 中查询日志

1. 打开 `https://grafana.<tenant-host>` 访问 Grafana
2. 导航至 **Explore**
3. 选择 **VictoriaLogs** 数据源
4. 使用查询构建器或直接编写查询语句

#### 筛选某个租户的所有日志

```text
tenant: "tenant-workload"
```

#### 按租户和命名空间筛选

```text
tenant: "tenant-workload" AND kubernetes_namespace_name: "default"
```

#### 筛选特定 Pod 的日志

```text
tenant: "tenant-workload" AND kubernetes_namespace_name: "default" AND kubernetes_pod_name: "my-app-6b7b8c9b89-ccqgf"
```

## 与应用集成

为了最大化日志可观测性，建议在应用中集成结构化日志记录与标签补充。

### 结构化日志

使用 JSON 等结构化日志格式，以便更高效地解析和查询：

```json
{
  "timestamp": "2023-10-01T12:00:00Z",
  "level": "INFO",
  "message": "User login successful",
  "user_id": "12345",
  "action": "login"
}
```

### 为日志补充标签

为日志添加自定义标签以增强过滤能力：

- **Tenant 标签**：为多租户场景自动添加
- **应用标签**：例如 `app_version`、`environment` 等自定义标签
- **业务标签**：领域特定的业务元数据

#### 应用配置示例

在应用中配置日志记录以输出结构化数据：

```python
import logging
import json

logger = logging.getLogger(__name__)

def log_event(level, message, **kwargs):
    log_entry = {
        "timestamp": datetime.utcnow().isoformat(),
        "level": level,
        "message": message,
        **kwargs
    }
    logger.info(json.dumps(log_entry))
```

请确保 Fluent Bit 解析器已正确配置以处理你的日志格式。安装详情请参见[监控设置](/docs/v1.7/operations/services/monitoring/setup/)。
