---
title: 应用备份与恢复
linkTitle: 备份与恢复
description: 使用 BackupJob、Plan 和 RestoreJob 备份与恢复托管数据库（Postgres、MariaDB、ClickHouse、Etcd）。
weight: 4
source_digest: sha256:70757065643fb3e1a52c7be954f14d19b1b53f6d2c86701cc2bc3c66d22b9c56
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何以租户用户身份备份和恢复 **Cozystack 托管数据库**（Postgres、MariaDB、ClickHouse 和 Etcd），包括运行一次性备份和定时备份、检查状态，以及从备份进行原地恢复或恢复到独立的目标实例。

{{% alert color="info" %}}
**存储和 `BackupClass` 均由平台配置。** Cozystack 提供了一个名为 `cozy-default` 的集群级 `BackupClass`，通过按 Kind 区分的 `strategies[]` 数组覆盖 Postgres、MariaDB、ClickHouse、Etcd、VMInstance 和 VMDisk。你只需在 `BackupJob` / `Plan` / `RestoreJob` 中按名称引用它即可——不存在按应用单独创建的 `BackupClass`，你也**无需**创建或提供 S3 凭据、端点或路径。平台会在每次运行 `BackupJob` 或 `RestoreJob` 之前，自动将凭据 Secret（`cozy-backups-creds`）投射到你的租户命名空间中。

如果你的管理员创建了其他同级 `BackupClass` 资源（例如不同的保留策略、不同的存储等），请向管理员询问名称，并在下方示例中替换 `cozy-default`。`BackupClass` 是集群级资源，因此无法使用租户 kubeconfig 列出——管理员会告知你哪些名称有效。

管理员请参阅[备份类](/docs/v1.7/operations/services/backup-classes/)指南。
{{% /alert %}}

{{% alert color="warning" %}}
**这些备份仅包含数据。** 每种策略都通过 Operator 的原生机制对数据库内容进行快照（CloudNativePG barman、mariadb-operator 转储、Altinity `clickhouse-backup`）。它们**不会**捕获 `apps.cozystack.io/*` CR、对应的 `HelmRelease`、Chart values 或 Operator 管理的 Secret。

要进行恢复，你必须选择以下方式之一：
- 保持源应用运行并进行原地恢复（各驱动会将数据重新引导到现有的 Operator 托管集群中）；**或者**
- 预先创建一个相同 Kind 的空目标应用，然后将数据恢复到其中。

如需包含应用 Helm release、CR 和 PVC 快照的备份（用于 VMInstance / VMDisk），请参阅[备份与恢复（虚拟机）](/docs/v1.7/virtualization/backup-and-recovery/)。
{{% /alert %}}

## 前置条件

- 一个 `BackupClass` 名称。默认安装中为 `cozy-default`，覆盖 `Postgres`、`MariaDB`、`ClickHouse` 和 `Etcd`。如果管理员创建了同级类，请在下方所有位置替换为该名称。
- 租户命名空间中已有一个托管数据库应用（`Postgres`、`MariaDB`、`ClickHouse` 或 `Etcd`）。
- `kubectl` 以及具有 `tenant-<ns>-admin` 角色的租户 kubeconfig。

以下示例假设租户命名空间为 `tenant-user`，请替换为你自己的命名空间。

## 运行备份

### 一次性备份

使用 `BackupJob` 执行临时备份（例如在进行高风险变更之前）：

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: BackupJob
metadata:
  name: my-postgres-adhoc
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres
  backupClassName: cozy-default
```

```bash
kubectl apply -f backupjob.yaml
kubectl -n tenant-user get backupjobs
kubectl -n tenant-user describe backupjob my-postgres-adhoc
```

当 `BackupJob` 达到 `phase: Succeeded` 时，驱动会创建一个同名的 `Backup` 对象。恢复时需引用该名称。

对于其他驱动，只需将 `Postgres` 替换为 `MariaDB`、`ClickHouse` 或 `Etcd`——`BackupClass`（`cozy-default`）保持不变；平台自带的备份类已为每种支持的 Kind 绑定了对应策略。

### 定时备份

使用 `Plan` 配置基于 Cron 的定期备份：

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: Plan
metadata:
  name: my-postgres-daily
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres
  backupClassName: cozy-default
  schedule:
    type: cron
    cron: "0 */6 * * *"   # every 6 hours
```

每次定时运行都会创建一个以 `Plan` 名称加时间戳后缀命名的 `BackupJob`（成功后生成对应的 `Backup`）。

```bash
kubectl apply -f plan.yaml
kubectl -n tenant-user get plans
kubectl -n tenant-user get backupjobs -l backups.cozystack.io/plan=my-postgres-daily
```

## 检查备份状态

列出命名空间中的 `BackupJob` 和 `Backup` 资源：

```bash
kubectl -n tenant-user get backupjobs
kubectl -n tenant-user get backups
```

排查失败的运行任务：

```bash
kubectl -n tenant-user get backupjob my-postgres-adhoc -o jsonpath='{.status.message}'
kubectl -n tenant-user describe backupjob my-postgres-adhoc
kubectl -n tenant-user get events --field-selector involvedObject.name=my-postgres-adhoc
```

如果 `status.message` 无法定位故障原因，请将 `BackupJob` 名称提供给管理员，由管理员检查驱动创建的 Operator 原生 CR（参见管理员指南中的[备份类](/docs/v1.7/operations/services/backup-classes/)）。

## 原地恢复

**原地恢复**会将备份重放到**同一个**应用中。当正在运行的数据库发生误删或数据损坏，且你希望继续以原名称使用该数据库时，可采用此方式进行回滚。

{{% alert color="warning" %}}
原地恢复具有**破坏性**。各个驱动会清除或覆盖源应用上的现有数据，备份时间点之后的任何写入都将丢失。如果无法承受最近写入的数据丢失，请改用[恢复到副本](#restore-to-a-copy)。
{{% /alert %}}

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: my-postgres-restore-inplace
  namespace: tenant-user
spec:
  backupRef:
    name: my-postgres-adhoc
  # targetApplicationRef omitted: driver restores into Backup.spec.applicationRef.
  # options:
  #   recoveryTime: "2026-05-01T12:00:00Z"   # Postgres only; RFC3339 PITR
```

```bash
kubectl apply -f restorejob.yaml
kubectl -n tenant-user get restorejobs
kubectl -n tenant-user describe restorejob my-postgres-restore-inplace
```

### 各驱动注意事项

- **Postgres（CNPG）**——驱动会删除运行中的 `cnpg.io/Cluster` 及其 PVC，然后从 Barman 归档中重新引导。在此期间连接会中断。支持通过 `spec.options.recoveryTime`（RFC3339 格式）进行时间点恢复；省略该字段则恢复到最新的 WAL。
- **MariaDB**——Operator 会通过 `mariadb-import` 将逻辑转储重放到运行中的 `MariaDB` 实例。已存在的表会发生冲突；如果你的转储不包含 `DROP TABLE`，请预先清空相关 schema。
- **ClickHouse**——Altinity 策略**不会**传递 `clickhouse-backup --rm`。你需要在提交 `RestoreJob` 之前自行删除源实例上冲突的表，否则操作会因重复表错误而失败。

## 恢复到副本 {#restore-to-a-copy}

**恢复到副本**会将备份重放到一个**不同的**、新创建的同类型（Kind）应用中。此方式适用于灾备演练、并行验证、分支数据库或迁移到新版本的上游 Operator。

首先，创建一个相同 Kind 的空目标应用。例如，创建一个空的 `Postgres`：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Postgres
metadata:
  name: my-postgres-restored
  namespace: tenant-user
spec:
  # ...same shape as the source, no bootstrap data required...
```

等待目标应用进入 Ready 状态，然后提交指向该目标应用的 `RestoreJob`：

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: my-postgres-restore-to-copy
  namespace: tenant-user
spec:
  backupRef:
    name: my-postgres-adhoc
  targetApplicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres-restored
```

源应用不会受到任何影响。**不支持**跨命名空间恢复——`targetApplicationRef` 是本地引用，目标应用必须与 `RestoreJob` 位于同一命名空间中。

## 限制与生命周期

- **仅限数据范围。** 不会捕获应用 CR、HelmRelease、Chart values 以及 Operator 管理的 Secret（例如 `cnpg.io` 超级用户 Secret、`clickhouse-installation` 用户等）。执行恢复到副本前，请先创建目标应用。
- **归档保留由驱动控制。** 删除 Cozystack `Backup` CR 仅移除制品引用，实际的 S3 对象仍会保留。各驱动执行各自的保留策略：
  - CNPG：通过策略上的 `retentionPolicy` 控制（由管理员管理；管理员示例中默认为 `30d`）。
  - MariaDB：通过 Operator 侧 `Backup` CR 上的 `cleanupStrategy` 或存储桶级别的轮转控制（由管理员管理）。
  - ClickHouse：由 Pod 内 sidecar 的保留配置控制。如需提前清除归档，请联系管理员——该操作需要调用 sidecar 上的 `clickhouse-backup` HTTP API。
- **ClickHouse 依赖 Chart 内的 sidecar。** Altinity 策略仅是一个轻量级 HTTP 客户端；备份本身在每个 `chi-*` Pod 内通过 `clickhouse-backup` 执行。如果在应用上禁用了 `backup.enabled`，也会同时禁用 BackupClass 流程。

## 故障排查

如果 `BackupJob` 或 `RestoreJob` 最终进入 `phase: Failed` 状态，请先查看命名空间内可见的诊断信息：

```bash
kubectl -n tenant-user get backupjob my-postgres-adhoc -o jsonpath='{.status.message}'
kubectl -n tenant-user get restorejob my-postgres-restore-inplace -o jsonpath='{.status.message}'
kubectl -n tenant-user describe backupjob my-postgres-adhoc
kubectl -n tenant-user get events --field-selector involvedObject.name=my-postgres-adhoc
```

如果上述信息无法说明失败原因，下一层诊断信息位于驱动创建的 Operator 原生 CR（`cnpg.io/Backup`、`k8s.mariadb.com/Backup`、`etcd-operator.cozystack.io/EtcdSnapshot`，或 ClickHouse 策略的 `Pod` 日志）中。租户 kubeconfig 无法访问这些资源——请将 `BackupJob` 名称提供给管理员，由管理员参考[备份类](/docs/v1.7/operations/services/backup-classes/)进行排查。

## 参见

- [备份类](/docs/v1.7/operations/services/backup-classes/)——管理员如何为数据库和虚拟机定义策略与 `BackupClass` 资源。
- [备份与恢复（虚拟机）](/docs/v1.7/virtualization/backup-and-recovery/)——面向 VMInstance / VMDisk 备份（HelmRelease + CR + PVC 快照）的对应指南。
