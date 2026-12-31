---
title: 从 v0.41 升级到 v1.0
linkTitle: 升级到 v1.0
description: 将 Cozystack 从 v0.41.x 升级到 v1.0 的分步指南
weight: 1
source_digest: sha256:8868d356485e3927aaa0215327ca127b2715e13986bf950230afaedb85137044
l10n: mt
translation_review: auto-reviewed
---

## 概述

v1.0 对 Cozystack 控制平面引入了重大架构变革：控制平面现已完全模块化，
由全新的 `cozystack-operator` 统一管理各个独立组件包。

核心变更包括：

- 旧版安装程序 Deployment 被 `cozystack-operator` 取代。
- 配置不再保存在 ConfigMap 中，而是通过 `Package` 自定义资源进行定义。
- 资产服务器（assets server）被单个 OCI 镜像取代。
- 引入了两个新的 CRD：`Package` 和 `PackageSource`。

底层实体依然是 Helm Release，因此在升级过程中不会重建或影响任何运行中的工作负载。

## 破坏性变更

本节列出 v1.0 引入的所有面向用户的破坏性变更。
其中大多数变更会由升级期间运行的平台迁移逻辑自动处理。
请在升级前仔细阅读此列表，以评估对工作负载的影响。

{{% alert color="warning" %}}
**FerretDB 用户请注意**：FerretDB 应用已被移除，且不提供自动迁移。
你必须在升级**之前**备份数据。详情请参阅下方的[移除 FerretDB](#ferretdb-removed)。
{{% /alert %}}

### MySQL 重命名为 MariaDB

`mysql` 应用已重命名为 `mariadb`，以准确反映其底层数据库引擎。

升级期间，所有 Kubernetes 资源均会自动重命名：

| 资源 | 升级前 | 升级后 |
|----------|--------|-------|
| 应用类型（Kind） | `MySQL` | `MariaDB` |
| HelmRelease 前缀 | `mysql-` | `mariadb-` |
| Service 名称 | `mysql-<name>-primary` | `mariadb-<name>-primary` |
| Secret 名称 | `mysql-<name>-credentials` | `mariadb-<name>-credentials` |
| PVC 名称 | `storage-mysql-<name>-*` | `storage-mariadb-<name>-*` |

{{% alert color="info" %}}
如果你的应用通过 Kubernetes DNS 名称连接到 MySQL 服务
（例如 `mysql-mydb-primary.<namespace>.svc`），迁移完成后需要将连接字符串更新为新的 `mariadb-` 前缀。
{{% /alert %}}

### 移除 FerretDB {#ferretdb-removed}

FerretDB 应用已从平台中彻底移除，且不提供自动迁移。

如果当前有正在运行的 FerretDB 实例，必须在升级前**备份所有数据**。
升级完成后，FerretDB 将不再作为托管应用提供。

### Virtual Machine 拆分为 VM Disk 和 VM Instance

原先单体式的 `virtual-machine` 应用已拆分为两个独立应用：

- **vm-disk** —— 管理虚拟机磁盘镜像。
- **vm-instance** —— 管理虚拟机实例，并引用由 `vm-disk` 创建的磁盘。

迁移过程完全自动，且会保留：
- 磁盘数据（PersistentVolume 会被保留并重新绑定）。
- Kube-OVN 的 IP 和 MAC 地址。
- 对外暴露虚拟机的 LoadBalancer IP。

此外，布尔字段 `running` 已被 `runStrategy` 取代：

| 旧值 | 新值 |
|-----------|-----------|
| `running: true` | `runStrategy: Always` |
| `running: false` | `runStrategy: Halted` |

`runStrategy` 字段还支持 `Manual`、`RerunOnFailure` 和 `Once`。

### 监控组件迁移至新部署方案

监控技术栈已完成重构。每个租户命名空间中名为 `monitoring` 的 HelmRelease 会迁移为名为 `monitoring-system` 的新发布版本。

该迁移过程自动完成——所有监控资源（VictoriaMetrics、Grafana、Alerta、VLogs）都会重新打标并由新的 HelmRelease 接管。

### VPC 子网格式从映射改为数组

VPC（VirtualPrivateCloud）配置中的 `subnets` 字段已从映射（map）更改为数组（array）。

**升级前：**
```yaml
subnets:
  my-subnet:
    cidr: 10.0.0.0/24
```

**升级后：**
```yaml
subnets:
  - name: my-subnet
    cidr: 10.0.0.0/24
```

现有 VPC 资源将自动完成迁移。

### 统一 MongoDB 用户与数据库配置

MongoDB 的用户配置格式已经重构。用户和数据库现在分别在独立的配置节中定义。

**升级前：**
```yaml
users:
  myuser:
    db: mydb
    roles:
      - name: readWrite
        db: mydb
```

**升级后：**
```yaml
users:
  myuser: {}
databases:
  mydb:
    roles:
      admin:
        - myuser
```

现有 MongoDB 实例将自动完成迁移。

### 移除 Tenant 的 `isolated` 字段

Tenant 配置中的 `isolated` 字段已被移除。现在所有租户都通过 Cilium 网络策略强制启用网络隔离，不再提供按租户豁免的开关。如果你此前依赖 `isolated: false` 允许租户间无限制通信，此做法将不再受支持。

租户命名空间内的工作负载仍需访问若干控制平面目标（如集群内 Kubernetes API 服务器、租户自身的 `etcd` 等）。
租户 chart 提供了一组 Cilium 网络策略，按**显式声明（opt-in）**原则通过 Pod 标签开放这些访问路径。如果租户命名空间内的某个 Pod 无法访问这些目标，请在其 Pod 模板上添加对应的标签：

| 目标 | Pod 标签 |
| --- | --- |
| 集群内 Kubernetes API 服务器 | `policy.cozystack.io/allow-to-apiserver: "true"` |
| Tenant 自有 `etcd` 集群服务（仅当租户创建时启用了 `etcd: true` 时适用） | `policy.cozystack.io/allow-to-etcd: "true"` |

租户 chart 安装的 `allow-to-apiserver` 策略会匹配 Cilium 内置的 `kube-apiserver` 实体，并由 Cilium 自动解析到真实的 API 服务器端点。你无需了解 Service CIDR 或 `kubernetes` Service 的地址，只需在 Pod 上添加该标签即可。

示例 —— 允许某个 Deployment 的 Pod 访问 `kube-apiserver`：

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-operator
spec:
  selector:
    matchLabels:
      app: my-operator
  template:
    metadata:
      labels:
        app: my-operator
        policy.cozystack.io/allow-to-apiserver: "true"
    spec:
      containers:
        - name: my-operator
          image: example.com/my-operator:v1.0.0
```

若未添加该标签，访问 `kube-apiserver` 的流量会被租户 chart 在每个租户命名空间中安装的 `allow-to-apiserver` `CiliumNetworkPolicy` 拦截。`allow-to-etcd` 遵循相同机制。

### 内部架构变更

以下内部变更不会直接影响应用工作负载，但与操作 Cozystack 内部资源的自动化脚本或自定义工具相关：

- **Flux AIO** 现由 `cozystack-operator` 统一安装和管理，不再作为独立组件存在。
- **CozystackResourceDefinition** CRD 已重命名为 **ApplicationDefinition**。
- **旧版安装程序**组件（`cozystack` Deployment 和 `cozystack-assets` StatefulSet）已被移除。
- **tenant-root** 命名空间与 HelmRelease 现通过 `cozystack-basics` 发布版本由 Helm 管理。

## 前置条件

### 1. 安装所需工具

迁移过程需要以下工具：

- **kubectl** 和 **jq** —— 标准集群管理工具。
- **helm** —— 用于安装新的 operator。
- **cozypkg** —— 用于管理 Package 和 PackageSource 资源的新 CLI 工具。
  请从 [Cozystack 发布页面](https://github.com/cozystack/cozystack/releases)下载。
- **cozyhr** —— 用于管理 HelmRelease 配置值的可选工具。
  请从 [cozyhr 仓库](https://github.com/cozystack/cozyhr/releases)下载。

### 2. 验证 kubectl 上下文

确认当前 kubectl 上下文指向待升级的集群：

```bash
kubectl config current-context
```

### 3. 先升级到最新的 v0.41.x

在迁移至 v1.0 之前，请确保当前运行的是最新的 v0.41 补丁版本。

检查当前版本：

```bash
kubectl get configmap -n cozy-system cozystack -o jsonpath='{.metadata.labels.cozystack\.io/version}'
```

如果当前处于更早版本，请先按照[标准升级流程](/docs/v0/operations/cluster/upgrade/)升级至最新的 v0.41.x。

### 4. 检查集群健康状况

升级前，确认所有 HelmRelease 均处于健康状态：

```bash
kubectl get hr -A | grep -v "True"
```

如果存在未就绪（非 `Ready`）的发布版本，请先排查解决后再继续。

## 升级步骤

### 步骤 1：保护关键资源

为 `cozy-system` 命名空间和 `cozystack-version` ConfigMap 添加注解，防止升级安装程序发布版本时 Helm 将其删除：

```bash
kubectl annotate namespace cozy-system helm.sh/resource-policy=keep --overwrite
kubectl annotate configmap -n cozy-system cozystack-version helm.sh/resource-policy=keep --overwrite
```

{{% alert color="warning" %}}
**此步骤为必需操作。** 若缺少这些注解，升级 Helm 安装程序发布版本可能会删除 `cozy-system` 命名空间及其中的所有资源。
{{% /alert %}}

### 步骤 2：安装 Cozystack Operator

使用 Helm 从 OCI 镜像仓库安装新的 operator。
该操作会部署 `cozystack-operator`，安装两个新 CRD（`Package` 和 `PackageSource`），
并为平台创建 `PackageSource` 资源。

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version <TARGET_VERSION> \
  --namespace cozy-system \
  --create-namespace \
  --take-ownership
```

将 `<TARGET_VERSION>` 替换为目标发布版本（例如 `1.0.0`）。

确认 operator 正在运行：

```bash
kubectl get pods -n cozy-system -l app=cozystack-operator
```

### 步骤 3：生成平台 Package

迁移脚本会读取 `cozy-system` 命名空间中现有的 ConfigMap（`cozystack`、`cozystack-branding`、`cozystack-scheduling`），
并将其转换为符合新配置结构的 `Package` 资源。

从 Cozystack 仓库下载并运行迁移脚本：

```bash
curl -fsSL https://raw.githubusercontent.com/cozystack/cozystack/main/hack/migrate-to-version-1.0.sh | bash
```

该脚本将执行以下操作：

1. 从现有的 ConfigMap 读取配置。
2. 将旧的包组合命名（`paas-*`）转换为新的变体命名（`isp-*`）。
3. 生成一个 `Package` 资源并输出供你审阅。
4. 在应用之前提示你确认。

{{% alert color="info" %}}
你也可以先将脚本下载到本地审阅后再运行：

```bash
curl -fsSL -o migrate-to-version-1.0.sh \
  https://raw.githubusercontent.com/cozystack/cozystack/main/hack/migrate-to-version-1.0.sh
chmod +x migrate-to-version-1.0.sh
./migrate-to-version-1.0.sh
```
{{% /alert %}}

### 步骤 4：监控迁移进度

应用平台 Package 后，operator 会立即启动迁移流程。
迁移会移除旧版安装程序 Deployment 和资产服务器，将现有清单转换为新格式，
并在全新的基于 Package 的管理模式下调谐所有组件。

监控 HelmRelease 状态：

```bash
kubectl get hr -A
```

等待所有发布版本均显示 `READY: True`。

### 步骤 5：清理旧版 ConfigMap

确认所有组件运行正常后，删除不再使用的旧版 ConfigMap：

```bash
kubectl delete configmap -n cozy-system cozystack cozystack-branding cozystack-scheduling
```

### 步骤 6：验证迁移结果

检查平台 Package 是否已完成调谐：

```bash
kubectl get packages.cozystack.io cozystack.cozystack-platform
```

执行完整的集群健康检查：

```bash
kubectl get hr -A | grep -v "True"
kubectl get pods -n cozy-system
```

如果有任何 HelmRelease 未进入 Ready 状态，请查看 operator 日志了解详情。

## 故障排查

### Operator 无法启动

如果 operator Pod 处于 CrashLoopBackOff 状态，请检查日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator --previous
```

### 迁移后 HelmRelease 卡住

迁移期间，部分 HelmRelease 在 operator 调谐过程中可能会暂时出现错误。
请等待几分钟后再次检查。如果问题依然存在，请参考
[故障排查检查清单](/docs/v1.7/operations/troubleshooting/#troubleshooting-checklist)。
