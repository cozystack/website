---
title: 监控故障排查
linkTitle: 故障排查
description: 诊断和解决 Cozystack 监控组件常见问题的指南
weight: 10
source_digest: sha256:7c81cfdc02a37f5654241424620a9237610b91bb270cb3c8f92c0f81acd1a54d
l10n: mt
translation_review: auto-reviewed
---

本指南提供 Cozystack 监控组件常见问题的排查步骤，涵盖指标采集、告警、可视化和日志收集。

## 诊断指标缺失

如果 Grafana 或 VictoriaMetrics 中没有出现预期指标，请按以下步骤排查：

### 检查 VMAgent 状态

确保 VMAgent 正在运行并正常采集指标：

```bash
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=vmagent
kubectl logs -n cozy-monitoring -l app.kubernetes.io/name=vmagent --tail=50
```

### 验证抓取目标

检查 VMAgent 是否能够抓取目标：

```bash
kubectl exec -n cozy-monitoring -c vmagent deploy/vmagent -- curl -s http://localhost:8429/targets | jq .
```

查找 `health: "up"` 的目标。如果目标处于 `down` 状态，请检查网络连通性和 RBAC 权限。

### 资源限制

如果 VMAgent 受到资源限制，请在监控配置中调高限额：

```yaml
vmagent:
  resources:
    limits:
      cpu: 500m
      memory: 1Gi
    requests:
      cpu: 100m
      memory: 256Mi
```

### 安全注意事项

确保启用了 TLS 以保障指标采集安全：

- 验证 VMAgent 配置中的证书。
- 检查 RBAC 角色是否允许 VMAgent 访问所需端点。

更多详情请参阅[监控部署与配置](/docs/v1.7/operations/services/monitoring/setup/)。

## 告警未送达

如果未收到告警，请排查 Alertmanager 和 Alerta。

### 检查 Alertmanager

验证 Alertmanager 是否正在处理告警：

```bash
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=alertmanager
kubectl logs -n cozy-monitoring -l app.kubernetes.io/name=alertmanager --tail=50
```

检查告警规则：

```bash
kubectl get prometheusrules -n cozy-monitoring
```

### 验证 Alerta 配置

确保 Alerta 配置正确：

```bash
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=alerta
kubectl logs -n cozy-monitoring -l app.kubernetes.io/name=alerta --tail=50
```

检查监控规格中的路由配置：

```yaml
alerta:
  alerts:
    telegram:
      token: "your-token"
      chatID: "your-chat-id"
```

### 扩展性问题

如果告警因数据量过大而出现延迟，请调整资源限制：

```yaml
alerta:
  resources:
    limits:
      cpu: 2
      memory: 2Gi
```

### 安全性

- 使用 RBAC 限制告警访问权限。
- 为告警端点启用 TLS。

配置详情请参阅[监控告警](/docs/v1.7/operations/services/monitoring/alerting/)。

## Grafana 问题

排查 Grafana 中的访问问题与数据源问题。

### 访问问题

如果无法访问 Grafana：

- 检查 Service 和 Ingress：

```bash
kubectl get svc,ingress -n <tenant-namespace> -l app.kubernetes.io/name=grafana
```

- 确认你的用户具备相应的 RBAC 权限。

### 数据源配置

确保数据源已正确连接：

1. 登录 Grafana。
2. 进入 **Configuration > Data Sources**。
3. 检查 VictoriaMetrics 数据源是否健康。

若状态异常，请更新 URL 和认证凭据。

### 资源限制

如遇性能问题，可增加 Grafana 的资源配额：

```yaml
grafana:
  resources:
    limits:
      cpu: 1
      memory: 1Gi
```

### 安全性

- 启用身份认证和授权。
- 为 Grafana 访问启用 TLS。

仪表板配置请参阅[监控仪表板](/docs/v1.7/operations/services/monitoring/dashboards/)。

## 日志收集问题

排查 Fluent Bit 和 VLogs 的相关问题。

### 检查 Fluent Bit

验证 Fluent Bit 是否正在收集日志：

```bash
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=fluent-bit
kubectl logs -n cozy-monitoring -l app.kubernetes.io/name=fluent-bit --tail=50
```

### 验证 VLogs

确认 VLogs 正在存储日志：

```bash
kubectl get pods -n cozy-monitoring -l app.kubernetes.io/name=vlogs
kubectl logs -n cozy-monitoring -l app.kubernetes.io/name=vlogs --tail=50
```

检查日志写入健康状态：

```bash
kubectl exec -n cozy-monitoring -c vlogs deploy/vlogs -- curl -s http://localhost:9428/health
```

### 扩展性

如果由于负载过高导致日志未能正常采集，请调整存储资源：

```yaml
logsStorages:
- name: default
  storage: 50Gi  # Increase storage
```

### 安全性

- 使用 RBAC 控制日志访问权限。
- 为日志传输启用 TLS。

更多信息请参阅[监控日志](/docs/v1.7/operations/services/monitoring/logs/)。
