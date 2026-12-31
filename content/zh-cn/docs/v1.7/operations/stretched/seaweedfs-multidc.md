---
title: SeaweedFS 多数据中心配置
linkTitle: SeaweedFS 多数据中心
description: 如何跨多个数据中心部署 SeaweedFS
weight: 175
source_digest: sha256:7aff263a18897a6d2b888758eb69b636c0a95e9156619c92ab3925e538266302
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何跨多个数据中心（“多数据中心 / multi-DC”）部署 SeaweedFS。
SeaweedFS 的多可用区配置自 Cozystack v0.34.0 起提供支持。

## SeaweedFS 多数据中心配置

要让 SeaweedFS 跨越多个数据中心，请以多数据中心模式创建一个新集群。

默认情况下，SeaweedFS 运行在单个数据中心（DC）中，且正在运行的单数据中心部署无法直接切换为多数据中心模式。
如需更改拓扑，请删除当前 SeaweedFS 实例并按所需模式重新创建。

推荐的操作流程如下：

1. 部署一个 `seaweedfs: false` 的租户。
2. 在该租户的命名空间中以所需拓扑创建一个新的 SeaweedFS 实例。
3. 将租户的 `seaweedfs` 字段修改为 `true`。

### 1. 创建不带 SeaweedFS 的 Tenant

早期 Cozystack 版本在 Tenant 对象上暴露的 `isolated` 字段已在 v1.0 中移除。
有关当前网络隔离模型的说明，请参阅升级说明中的[Tenant `isolated` 标志已移除](/docs/v1.7/operations/upgrades/#tenant-isolated-flag-removed)。

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: dev
  namespace: tenant-root
spec:
  etcd: false
  host: ""
  ingress: false
  monitoring: false
  seaweedfs: false
```

### 2. 以多可用区模式部署 SeaweedFS

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: SeaweedFS
metadata:
  name: seaweedfs
  namespace: tenant-dev
spec:
  host: dev.s3.example.org
  replicas: 4
  size: 100Gi
  topology: MultiZone
  zones:
    dc1: {}
    dc2: {}
    dc3: {}
```

在此示例中，SeaweedFS 会启动 12 个卷服务器（4 个副本 × 3 个可用区）。

参数 `zones` 列出每个数据中心。
可用区内未设置的任何参数都会继承顶层配置（如副本数、容量大小等）。

### 3. 在租户中启用 SeaweedFS

SeaweedFS 实例就绪后，在租户中启用它。
应用以下更新后的资源定义：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: dev
  namespace: tenant-root
spec:
  etcd: false
  host: ""
  ingress: false
  monitoring: false
  seaweedfs: true
```

现在该租户树下的所有位置均已支持创建存储桶。

## 使用远端 SeaweedFS 实例

你可以将一个 SeaweedFS 部署暴露给其他 Cozystack 集群，让它们以 Client 模式接入。

### 1. 暴露 SeaweedFS

配置 Filer 的 gRPC 端点，并将允许连接的网络加入白名单：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: SeaweedFS
metadata:
  name: seaweedfs
  namespace: tenant-dev
spec:
  host: dev.s3.example.org
  replicas: 4
  size: 100Gi
  topology: MultiZone
  zones:
    dc1: {}
    dc2: {}
    dc3: {}
  filer:
    grpcHost: filer-dev.s3.example.org
    whitelist:
      - 0.0.0.0/0   # expose to all networks (adjust for production)
```

### 2. 配置远端 SeaweedFS

在另一个集群中消费该远端 SeaweedFS 实例：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: SeaweedFS
metadata:
  name: seaweedfs
spec:
  host: dev.s3.example.org
  topology: Client
  filer:
    grpcHost: filer-dev.s3.example.org
```

### 3. 启用对远端 SeaweedFS 的访问

要让本地集群能够向远端 SeaweedFS Filer 进行认证，请从远端集群导出 `seaweedfs-client-cert` Secret：

```bash
kubectl get secret seaweedfs-client-cert -n tenant-dev -o yaml \
  > seaweedfs-client-cert.yaml
```

打开 `seaweedfs-client-cert.yaml` 并删除其中的 `namespace`、`labels` 和 `annotations` 字段。
这些字段属于远端集群，不应重新应用到本地。
清理后的清单大致如下所示：

```yaml
apiVersion: v1
kind: Secret
type: kubernetes.io/tls
metadata:
  name: seaweedfs-client-cert
data:
  tls.crt: ...
  tls.key: ...
```

将该 Secret 应用到本地集群的目标命名空间中：

```bash
kubectl apply -f seaweedfs-client-cert.yaml -n tenant-root
```

> **注意：**
> 在 Client 模式下，集群不会创建任何卷服务器，而是直接复用远端 SeaweedFS 实例执行所有存储桶操作。
