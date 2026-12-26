---
title: 监控告警
linkTitle: 告警
description: 使用 Alerta 和 Alertmanager 在 Cozystack 监控系统中配置和管理告警。
weight: 36
source_digest: sha256:dd2b0734af3276110e8bc1cce1422822c8848283de8f7913aad35ed08a5a4963
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 的告警系统集成了 Prometheus、Alertmanager 和 Alerta，提供全面的监控与通知能力。告警基于 VMAgent 采集并存储于 VMCluster 中的指标生成，随后经由 Alertmanager 进行分组与去重，最终由 Alerta 管理并通过 Telegram、Slack 等多种渠道发送通知。

### 告警流程

```mermaid
sequenceDiagram
    participant P as Prometheus
    participant AM as Alertmanager
    participant A as Alerta
    participant T as Telegram
    participant S as Slack
    P->>AM: Send Alert
    AM->>A: Forward Alert
    A->>T: Send Notification
    A->>S: Send Notification
```

## 在 Alerta 中配置告警

Alerta 是集成在 Cozystack 监控栈中的告警系统。它负责处理来自多个来源的告警，并通过多种渠道发送通知。

### 告警规则

告警基于监控配置中定义的 Prometheus 规则生成。你可以通过修改租户命名空间中的 PrometheusRule 资源来配置自定义告警规则。

要创建自定义告警，请定义 PrometheusRule 清单，在其中编写在满足告警条件时求值为 true 的表达式。每条规则包含：

- **expr**：要求值的 PromQL 表达式。
- **for**：触发告警前条件必须持续为 true 的时长。
- **labels**：元数据（例如 severity）。
- **annotations**：用于通知的描述性信息。

自定义告警规则示例：

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: custom-alerts
  namespace: tenant-name
spec:
  groups:
  - name: custom.rules
    rules:
    - alert: HighCPUUsage
      expr: (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))) * 100 > 80
      for: 5m
      labels:
        severity: warning
      annotations:
        summary: "High CPU usage detected"
        description: "CPU usage is above 80% for more than 5 minutes"
```

### 严重级别

Alerta 支持以下严重级别：

- **informational**：低优先级提示信息
- **warning**：需要关注的潜在问题
- **critical**：需要立即处理的紧急问题
- **major**：影响运行的重大问题
- **minor**：轻微问题

可以在 Alerta 配置中指定哪些严重级别触发通知。

### 集成渠道

#### Telegram 集成

要启用 Telegram 通知，请在监控设置中配置以下内容：

```yaml
alerta:
  alerts:
    telegram:
      token: "your-telegram-bot-token"
      chatID: "chat-id-1,chat-id-2"
      disabledSeverity:
        - informational
```

#### Slack 集成

配置 Slack 通知：

```yaml
alerta:
  alerts:
    slack:
      url: "https://hooks.slack.com/services/YOUR/SLACK/WEBHOOK"
      disabledSeverity:
        - informational
        - warning
```

#### 邮件集成

要启用邮件通知：

```yaml
alerta:
  alerts:
    email:
      smtpHost: "smtp.example.com"
      smtpPort: 587
      smtpUser: "alerts@example.com"
      smtpPassword: "your-password"
      fromAddress: "alerts@example.com"
      toAddress: "team@example.com"
      disabledSeverity: 
        - informational
```

#### PagerDuty 集成

配置 PagerDuty 通知：

```yaml
alerta:
  alerts:
    pagerduty:
      serviceKey: "YOUR_PAGERDUTY_INTEGRATION_KEY"
      disabledSeverity:
        - informational
        - warning
```

详细配置选项请参见[监控中心参考](/docs/v1.7/operations/services/monitoring/)。

## 告警示例

以下是系统监控的常见告警示例：

### CPU 使用率告警

```yaml
- alert: HighCPUUsage
  expr: 100 - (avg by(instance) (irate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 80
  for: 5m
  labels:
    severity: warning
  annotations:
    summary: "High CPU usage on {{ $labels.instance }}"
    description: "CPU usage is {{ $value }}% for more than 5 minutes"
```

### 内存使用率告警

```yaml
- alert: HighMemoryUsage
  expr: (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100 > 90
  for: 5m
  labels:
    severity: critical
  annotations:
    summary: "High memory usage on {{ $labels.instance }}"
    description: "Memory usage is {{ $value }}% for more than 5 minutes"
```

### 磁盘空间告警

```yaml
- alert: LowDiskSpace
  expr: (node_filesystem_avail_bytes / node_filesystem_size_bytes) * 100 < 10
  for: 5m
  labels:
    severity: critical
  annotations:
    summary: "Low disk space on {{ $labels.instance }}"
    description: "Disk space available is {{ $value }}% for more than 5 minutes"
```

### WorkloadNotOperational 告警

```yaml
- alert: WorkloadNotOperational
  expr: up{job="workload-monitor"} == 0
  for: 1m
  labels:
    severity: critical
  annotations:
    summary: "Workload {{ $labels.workload }} is not operational"
    description: "Workload monitor reports the workload is down"
```

### 网络接口故障告警

```yaml
- alert: NetworkInterfaceDown
  expr: node_network_up{device!~"lo"} == 0
  for: 2m
  labels:
    severity: critical
  annotations:
    summary: "Network interface {{ $labels.device }} is down on {{ $labels.instance }}"
    description: "Network interface has been down for more than 2 minutes"
```

### Kubernetes Pod 崩溃告警

```yaml
- alert: KubernetesPodCrashLooping
  expr: rate(kube_pod_container_status_restarts_total[10m]) > 0.5
  for: 5m
  labels:
    severity: warning
  annotations:
    summary: "Pod {{ $labels.pod }} is crash looping"
    description: "Pod is restarting more than once every 2 minutes"
```

### 高网络延迟告警

```yaml
- alert: HighNetworkLatency
  expr: node_network_receive_bytes_total / node_network_receive_packets_total > 1500
  for: 5m
  labels:
    severity: warning
  annotations:
    summary: "High network latency on {{ $labels.instance }}"
    description: "Average packet size exceeds 1500 bytes, indicating potential latency issues"
```

## 管理告警

### 告警升级

可以根据持续时间和严重级别对告警进行升级。在 Alerta 中配置升级策略，即可在告警长期未解决时自动提升严重级别或通知额外渠道。

告警升级有助于确保关键问题得到及时响应。可以基于以下条件定义升级规则：

- 时间阈值（例如 15 分钟后升级）
- 严重级别
- 告警属性（例如特定服务或环境）

升级配置示例：

- warning 告警在 30 分钟后升级为 critical
- critical 告警立即通知值班人员
- major 告警在 1 小时后通知管理人员

如需在 Alerta 中配置升级策略，可通过 Web 界面或 API 为不同告警类型设置升级规则。

### 告警静默

可以使用 Alerta 的静默（silencing）功能临时抑制告警。这在维护窗口、计划停机或排查已知问题期间非常有用，可避免触发冗余通知。

可以为特定告警创建静默规则，也可以基于环境、资源或事件类型等过滤条件批量静默。被静默的告警仍可在 Alerta 仪表板中查看，但不会发送通知。

创建静默规则的步骤如下：

1. 进入 Alerta Web 界面
2. 导航至 Alerts 页面
3. 选择要静默的告警，或使用过滤器选中多条告警
4. 选择“Silence”，并设置持续时间和原因

也可以通过 API 创建：

```bash
curl -X POST https://alerta.example.com/api/v2/silences \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "environment": "production",
    "resource": "server-01",
    "event": "HighCPUUsage",
    "startTime": "2023-12-01T00:00:00Z",
    "duration": 3600,
    "comment": "Scheduled maintenance"
  }'
```

此外，还可以通过 Alertmanager 管理静默，以实现更高级的基于路由的告警抑制。

## Alertmanager 配置

Alertmanager 负责在发送通知前对告警进行路由、分组和去重。它作为 Prometheus 与 Alerta 等通知系统之间的中介组件运行。

### 分组

可以按标签对告警分组，以减少告警噪声并防止告警疲劳。在 Alertmanager 配置中设置分组：

```yaml
route:
  group_by: ['alertname', 'cluster', 'namespace']
  group_wait: 10s
  group_interval: 10s
  repeat_interval: 1h
  receiver: 'default'
```

- **group_by**：用于对告警分组的标签
- **group_wait**：发送首次通知前的等待时间
- **group_interval**：同一分组两次通知之间的间隔
- **repeat_interval**：重复发送通知的最短时间间隔

### 路由

根据标签将告警路由至不同的接收方，实现精准通知：

```yaml
route:
  receiver: 'default'
  routes:
  - match:
      severity: critical
    receiver: 'critical-alerts'
  - match:
      team: devops
    receiver: 'devops-team'
  - match_re:
      namespace: 'kube-.*'
    receiver: 'kubernetes-alerts'

receivers:
- name: 'default'
  slack_configs:
  - api_url: 'https://hooks.slack.com/services/YOUR/SLACK/WEBHOOK'
    channel: '#alerts'
- name: 'critical-alerts'
  pagerduty_configs:
  - service_key: 'YOUR_PAGERDUTY_KEY'
- name: 'devops-team'
  email_configs:
  - to: 'devops@example.com'
    from: 'alertmanager@example.com'
    smarthost: 'smtp.example.com:587'
    auth_username: 'alertmanager@example.com'
    auth_password: 'password'
- name: 'kubernetes-alerts'
  webhook_configs:
  - url: 'http://alerta.example.com/api/webhooks/prometheus'
    send_resolved: true
```

### 抑制

使用抑制规则在其他相关告警正在触发时屏蔽特定告警：

```yaml
inhibit_rules:
- source_match:
    alertname: 'NodeDown'
  target_match:
    alertname: 'PodCrashLooping'
  equal: ['node']
```

有关 Alertmanager 配置的更多信息，请参考[官方文档](https://prometheus.io/docs/alerting/latest/alertmanager/)。
