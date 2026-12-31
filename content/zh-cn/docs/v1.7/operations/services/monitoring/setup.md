---
title: 监控设置
linkTitle: 设置
description: Cozystack 监控系统的安装与配置指南
weight: 2
source_digest: sha256:3a1eb388073d0f66875e39dad2836d6ff67ae0adb6d5cbd800eed38bbc580527
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 为 Kubernetes 集群和应用提供了全面的监控与告警系统。该系统基于 Victoria Metrics 存储指标和日志，使用 Grafana 进行可视化展示，使用 Alerta 进行告警管理，并使用 WorkloadMonitor 监控应用状态。

整体架构分为两个层级：

- **系统级**：监控集群基础设施
- **Tenant 专属级**：为每个租户提供隔离的监控体系

## 安装监控

### 系统监控

系统监控会在平台部署期间通过 `packages/apps/kubernetes/templates/helmreleases/monitoring-agents.yaml` 中的 `monitoring-agents` HelmRelease 自动安装。

如需通过本地 Chart 手动安装：

```bash
helm upgrade --install monitoring-agents ./packages/system/monitoring-agents -n cozy-monitoring --create-namespace
```

### Tenant 监控

为特定租户启用监控可通过 patch 对应的 Tenant 资源（CRD `apps.cozystack.io/v1alpha1/Tenant`）完成。

#### 通过控制台界面

1. 打开 Cozystack 控制台
2. 进入租户管理页面
3. 选择目标租户，在配置值中设置 `monitoring: true`

#### 通过命令行

```bash
kubectl patch tenant <tenant-name> --type merge -p '{"spec":{"values":{"monitoring": true}}}'
```

激活后，FluxCD 会依据模板 `packages/apps/tenant/templates/monitoring.yaml` 自动在租户命名空间中部署 `monitoring` HelmRelease。

## 组件架构

### 系统级

#### VMAgent
- **职责**：采集集群指标的代理组件
- **配置**：
  - 抓取间隔：30 秒
  - 外部标签：`cluster: cozystack, tenant: tenant-root`
  - 远程写入：写入 `tenant-root` 的 VMCluster（shortterm 和 longterm）
- **指标来源**：
  - Kubernetes API（Pod、Service、Deployment）
  - kube-state-metrics
  - Node Exporter
  - cAdvisor（通过 kubelet）

#### VMRule
- **记录规则（Recording Rules）**：聚合指标
  - `container_memory:kmem` ——容器内核内存
  - `kube_persistentvolume_is_local` ——本地 PV
  - `kube_controller_pod` ——Pod 与控制器的关联关系
- **告警规则（Alerting Rules）**：标准 Prometheus 告警
  - `TargetDown` ——目标不可用
  - `Watchdog` ——测试告警
  - Kubernetes 专项告警（apiserver、etcd、节点、Pod）

#### Fluent Bit
- **职责**：采集与汇聚日志
- **输入**：
  - 容器日志：`/var/log/containers/*.log`
  - Kubernetes 事件
  - 审计日志：`/var/log/audit/kube/*.log`
- **输出**：Victoria Logs（`vlogs-generic.tenant-root.svc:9428`）
- **解析器**：docker、cri、kubernetes 元数据

#### Alertmanager
- **职责**：告警路由
- **配置**：
  - 按 `alertname`、`namespace`、`cluster` 分组
  - 路由：Alerta webhook，以及丢弃 `severity="none"` 的黑洞路由
- **集成**：通过 webhook 发送至 Alerta 以触发通知

### Tenant 专属级

#### Victoria Metrics 集群
- **组件**：
  - `vminsert`：指标写入（2 个副本）
  - `vmselect`：指标查询（2 个副本，2Gi 缓存）
  - `vmstorage`：指标存储（2 个副本，10Gi PVC）
- **存储策略**：
  - Shortterm：保留 3 天，去重间隔 15 秒
  - Longterm：保留 14 天，去重间隔 5 分钟
  - 副本数：2

#### Victoria Logs
- **职责**：存储结构化日志
- **配置**：保留 1 年，10Gi PVC

#### Grafana
- **职责**：指标和日志可视化
- **数据库**：PostgreSQL（10Gi PVC）
- **数据源**：
  - Victoria Metrics（指标）
  - Victoria Logs（日志）
- **Ingress**：`grafana.{tenant-host}`
- **资源**：2 个副本，上限 1 CPU / 1Gi 内存
- **仪表板**：预置覆盖所有 Cozystack 组件的仪表板

#### Alerta
- **职责**：集中式告警管理
- **数据库**：PostgreSQL（10Gi PVC）
- **通知渠道**：Telegram、Slack
- **API**：通过 API 密钥保护
- **Ingress**：`alerta.{tenant-host}`

#### VMAlert（租户）
- **职责**：租户侧告警规则求值
- **数据源**：shortterm 的 vmselect
- **远程写入**：写回 shortterm 的 vminsert
- **求值间隔**：15 秒

#### VMAgent（租户）
- **职责**：从租户命名空间采集指标
- **选择器**：`namespace.cozystack.io/monitoring`
- **外部标签**：`cluster: cozystack, tenant: {namespace}`
- **远程写入**：shortterm 和 longterm 的 vminsert

## 应用监控

### WorkloadMonitor CRD

WorkloadMonitor（`cozystack.io/v1alpha1/WorkloadMonitor`）主要用于计费、跟踪工作负载状态和采集资源指标，告警是其附加功能。

#### 规格定义

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkloadMonitor
metadata:
  name: mysql-instance
spec:
  replicas: 1
  minReplicas: 1
  kind: mysql
  type: mysql
  selector:
    app.kubernetes.io/instance: mysql-instance
  version: "10.11"
```

#### 状态

```yaml
status:
  operational: true  # true if AvailableReplicas >= MinReplicas
  availableReplicas: 1
  observedReplicas: 1
```

### WorkloadMonitor 控制器

- 按选择器跟踪 Pod、PVC 和 Service
- 创建包含计费聚合指标的 Workload CRD
- 通过 kube-state-metrics 暴露指标

### 告警集成

尽管 WorkloadMonitor 面向计费场景设计，但它同样与告警系统集成。当 `cozy_workload_status_operational{operational="false"} == 1` 时会触发告警：

1. VMAlert 对规则求值
2. 将告警发送给 Alertmanager
3. Alertmanager 将告警路由至 Alerta
4. Alerta 发送通知（Telegram / Slack）

### 应用示例

#### MySQL

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkloadMonitor
metadata:
  name: {{ .Release.Name }}
spec:
  replicas: {{ .Values.replicas }}
  minReplicas: 1
  kind: mysql
  type: mysql
  selector:
    app.kubernetes.io/instance: {{ .Release.Name }}
  version: {{ .Chart.Version }}
```

#### Kafka

Kafka 配置：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkloadMonitor
metadata:
  name: {{ .Release.Name }}-kafka
spec:
  replicas: {{ .Values.kafka.replicas }}
  minReplicas: 1
  kind: kafka
  type: kafka
  selector:
    app.kubernetes.io/name: kafka
    app.kubernetes.io/instance: {{ .Release.Name }}
  version: {{ .Chart.Version }}
```

Zookeeper 配置：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: WorkloadMonitor
metadata:
  name: {{ .Release.Name }}-zookeeper
spec:
  replicas: {{ .Values.zookeeper.replicas }}
  minReplicas: 1
  kind: zookeeper
  type: zookeeper
  selector:
    app.kubernetes.io/name: zookeeper
    app.kubernetes.io/instance: {{ .Release.Name }}
  version: {{ .Chart.Version }}
```

PostgreSQL、Redis、ClickHouse、RabbitMQ、NATS 及其他应用采用类似配置。

## 数据流

```mermaid
graph TD
    subgraph "System Level (tenant-root)"
        SYS_VMA[VMAgent System]
        SYS_FB[Fluent Bit]
        SYS_VM[VMCluster tenant-root]
        SYS_VL[VLogs tenant-root]
        SYS_AM[Alertmanager]
    end
    
    subgraph "Tenant Level"
        T_VMA[VMAgent Tenant]
        T_VM[VMCluster Tenant<br/>shortterm + longterm]
        T_VL[VLogs Tenant]
        T_VA[VMAlert Tenant]
        T_AM[Alertmanager Tenant]
        T_AL[Alerta Tenant]
        T_G[Grafana Tenant]
        T_WM[WorkloadMonitor]
    end
    
    SYS_VMA -->|metrics| SYS_VM
    SYS_FB -->|logs| SYS_VL
    SYS_AM -->|alerts| T_AL
    
    T_VMA -->|metrics| T_VM
    T_VA -->|read| T_VM
    T_VA -->|write| T_VM
    T_VA -->|alerts| T_AM
    T_AM -->|webhook| T_AL
    T_AL -->|Telegram/Slack| Users
    T_G -->|datasources| T_VM
    T_G -->|datasources| T_VL
    T_WM -->|metrics| T_VMA
    
    Apps[Applications<br/>MySQL, Kafka, etc.] --> T_WM
    Infra[Infrastructure<br/>Pods, Nodes, etc.] --> SYS_VMA
    Infra --> SYS_FB
```

## 配置与设置

### values.yaml 参数

#### 系统监控（`packages/system/monitoring-agents/values.yaml`）

```yaml
# VMAgent
vmagent:
  shardCount: 1
  externalLabels:
    cluster: cozystack
    tenant: tenant-root
  remoteWrite:
    - url: "http://vminsert-shortterm.tenant-root.svc:8480/insert/0/prometheus"
    - url: "http://vminsert-longterm.tenant-root.svc:8480/insert/0/prometheus"

# Fluent Bit
fluent-bit:
  inputs:
    - tail:
        path: /var/log/containers/*.log
    - kubernetes_events:
        kube_url: https://kubernetes.default.svc:443
  outputs:
    - vlogs:
        url: http://vlogs-generic.tenant-root.svc:9428
```

#### Tenant 监控（`packages/extra/monitoring/values.yaml`）

```yaml
# VMCluster
metricsStorages:
  shortterm:
    retention: "3d"
    deduplication: "15s"
  longterm:
    retention: "14d"
    deduplication: "5m"

# Grafana
grafana:
  host: grafana.example.com
  resources:
    limits:
      cpu: 1
      memory: 1Gi

# Alerta
alerta:
  host: alerta.example.com
  telegram:
    token: "your-telegram-token"
  slack:
    webhook: "your-slack-webhook"
```

### Grafana 仪表板

Cozystack 预置了以下领域的仪表板：

- **Kubernetes**：节点、Pod、控制平面
- **Victoria Metrics**：集群、代理、告警
- **应用**：nginx、postgres、redis、kafka、mysql 等
- **Flux**：控制平面、统计信息
- **存储**：linstor、seaweedfs

仪表板列表定义在 `packages/extra/monitoring/dashboards.list` 中。

访问 Grafana 的步骤如下：

1. 打开 `https://grafana.{tenant-host}`
2. 使用默认凭据（admin/admin）或已配置的凭据登录
3. 在 Dashboards 页面浏览预置仪表板

## 安全性与可扩展性

### 安全性

- **RBAC**：为服务账号授予最小权限
- **网络策略（Network Policies）**：限制组件间的网络通信
- **TLS**：为 Ingress 配置 TLS 证书
- **API 密钥**：用于 Alerta 身份认证

### 可扩展性

- **Pod 水平自动扩缩容（HPA）**：适用于 VM 组件
- **资源限制**：可配置 CPU 和内存限制
- **存储**：支持可配置 storageClass 的 PVC
- **分片（Sharding）**：VMAgent 支持负载分片

## 集成能力

- **Alertmanager**：Webhook、邮件、PagerDuty、Slack
- **Grafana**：Victoria Metrics、Loki 插件
- **外部存储**：远程写入外部 VM 实例
- **GitOps**：通过 FluxCD 进行声明式管理

## 诊断与故障排查

### 状态检查

运行以下命令验证监控部署状态：

```bash
# Check VMCluster status
kubectl get vmcluster -n <tenant-namespace>

# Check VMAgent pods
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=vmagent

# Check Grafana pods
kubectl get pods -n <tenant-namespace> -l app.kubernetes.io/name=grafana

# Check Alerta pods
kubectl get pods -n <tenant-namespace> -l app.kubernetes.io/name=alerta

# Check WorkloadMonitor status
kubectl get workloadmonitor -n <tenant-namespace>
```

### 查看日志

```bash
# VMAgent logs
kubectl logs -n cozy-monitoring deployment/vmagent

# VMAlert logs
kubectl logs -n <tenant-namespace> deployment/vmalert

# Fluent Bit logs
kubectl logs -n cozy-monitoring daemonset/fluent-bit

# Grafana logs
kubectl logs -n <tenant-namespace> deployment/grafana
```

### 常见问题

- **未采集到指标**：检查 VMServiceScrape 资源中的标签选择器
- **告警未触发**：检查 VMRule 资源中的规则及 Alertmanager 配置
- **未收到日志**：检查 Fluent Bit 配置及输出目标
- **WorkloadMonitor 未生效**：检查选择器标签和 CRD 状态
- **无法访问 Grafana**：检查 Ingress 配置和 TLS 证书
- **Alerta 通知发送失败**：检查 API 密钥和 webhook URL

### 其他排查命令

```bash
# Check VMCluster health
kubectl describe vmcluster -n <tenant-namespace>

# List active alerts
kubectl get prometheusrules -n <tenant-namespace>

# Check network policies
kubectl get networkpolicies -n <tenant-namespace>

# Verify RBAC permissions
kubectl auth can-i get pods --as=system:serviceaccount:<namespace>:<serviceaccount>
```

本文档基于对实际项目代码的分析，涵盖了 Cozystack 中监控与告警系统的各个方面。
