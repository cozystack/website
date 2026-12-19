---
title: 备份与恢复
linkTitle: 备份与恢复
description: 如何使用 BackupJob 和 Plan 创建并管理 VMInstance 与 VMDisk 资源的备份。
weight: 40
aliases:
- /docs/v1.7/guides/backups
- /docs/v1.7/kubernetes/backup-and-recovery
source_digest: sha256:8c8e6c219af49751518727d8e0c31781983dabfbf7b18ed2693ba9c1e3eeb57a
l10n: mt
translation_review: auto-reviewed
---

集群备份**策略**和 **BackupClass** 由集群管理员配置。如果你的租户尚未配备 BackupClass，请联系管理员按照[备份类（Backup Classes）](/docs/v1.7/operations/services/backup-classes/)指南配置存储、策略和 BackupClass。

本指南面向租户用户，介绍如何备份和恢复 **VMInstance** 与 **VMDisk** 资源，包括执行一次性备份和定时备份、检查备份状态，以及使用 RestoreJob 从备份恢复。

Cozystack 底层使用 [Velero](https://velero.io/docs/v1.17/) 实现备份存储和卷快照。

{{% alert color="info" %}}
本指南仅涵盖虚拟机备份（由 Velero 打包的 HelmRelease、自定义资源以及 PVC 快照）。如需了解托管数据库（Postgres、MariaDB、ClickHouse、FoundationDB）的纯数据备份，请参阅[应用备份与恢复](/docs/v1.7/applications/backup-and-recovery/)。
{{% /alert %}}

## 前置条件

- 集群管理员已为你的集群启用 Velero 附加组件。
- 管理员已为你的租户命名空间提供至少一个可用的 **BackupClass**。
- 本地已安装 `kubectl` 并配置好目标集群的 kubeconfig。

## 列出可用的 BackupClass

BackupClass 定义了备份的存储位置和方式。你只能使用管理员创建的 BackupClass。

```bash
kubectl get backupclasses
```

示例输出：

```
NAME           AGE
cozy-default   14m
```

`cozy-default` 是平台随附的默认 BackupClass，其 `strategies[]` 数组同时为 `VMInstance` 和 `VMDisk` 绑定了 Velero 驱动。创建 BackupJob 或 Plan 时可直接使用该名称；如果管理员创建了其他同类 BackupClass，也可替换为相应名称。

{{% alert color="info" %}}
**新集群初始化窗口期。** 在全新安装的集群中，`helm install` 返回后的数十秒内，Velero 的 `BackupStorageLocation` `cozy-default` 会报告 `Unavailable`，直到平台的凭据投射器将 `cozy-backups-creds` 写入 `cozy-velero`。在此窗口期内，Velero 会拒绝针对 `storageLocation: cozy-default` 的新 `Backup` 和 `Restore` 请求。如果你提交的 BackupJob 立即因涉及存储的 Velero 错误而失败，请稍后重试，或请管理员检查 `kubectl -n cozy-velero get bsl cozy-default -o jsonpath='{.status.phase}'` 是否返回 `Available`。详情请参阅[Backup Classes 管理员指南](/docs/v1.7/operations/services/backup-classes/)。
{{% /alert %}}

## 备份 VMInstance

VMInstance 备份会捕获虚拟机配置以及所有已挂载的 VMDisk 卷。

### 一次性备份

需要执行单次备份时（例如在进行高风险变更之前），可使用 **BackupJob**。

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: BackupJob
metadata:
  name: my-vm-backup
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: VMInstance
    name: my-vm
  backupClassName: cozy-default
```

应用配置并观察状态：

```bash
kubectl apply -f backupjob.yaml
kubectl get backupjobs -n tenant-user
kubectl describe backupjob my-vm-backup -n tenant-user
```

BackupJob 成功完成后，会创建一个同名的 **Backup** 对象（`my-vm-backup`）。恢复时需使用该名称。

### 定时备份

使用 **Plan** 按计划定期执行备份。

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: Plan
metadata:
  name: my-vm-daily
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: VMInstance
    name: my-vm
  backupClassName: cozy-default
  schedule:
    cron: "0 2 * * *"   # Every day at 02:00
```

应用配置并检查状态：

```bash
kubectl apply -f plan.yaml
kubectl get plans -n tenant-user
kubectl describe plan my-vm-daily -n tenant-user
```

每次计划触发都会创建一个 BackupJob（成功后生成对应的 Backup 对象），其名称以该 Plan 名称加时间戳后缀组成。

## 备份 VMDisk

你也可以单独备份 VMDisk，例如在不包含虚拟机配置的情况下仅捕获某块特定磁盘。

{{% alert color="info" %}}
所使用的 BackupClass 必须包含针对 `VMDisk` 的策略。如果缺失，请联系管理员添加（参见[备份类（Backup Classes）](/docs/v1.7/operations/services/backup-classes/)）。
{{% /alert %}}

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: BackupJob
metadata:
  name: my-disk-backup
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: VMDisk
    name: my-disk
  backupClassName: cozy-default
```

应用配置并检查状态：

```bash
kubectl apply -f backupjob-disk.yaml
kubectl get backupjobs -n tenant-user
kubectl describe backupjob my-disk-backup -n tenant-user
```

## 检查备份状态

列出命名空间中的所有 BackupJob：

```bash
kubectl get backupjobs -n tenant-user
```

查看特定 BackupJob 的详情，了解当前阶段和任何错误信息：

```bash
kubectl describe backupjob my-vm-backup -n tenant-user
```

列出已生成的 Backup 对象（每个已完成的 BackupJob 对应一个）：

```bash
kubectl get backups -n tenant-user
```

列出由某个 Plan 创建的 BackupJob：

```bash
kubectl get backupjobs -n tenant-user -l backups.cozystack.io/plan=my-vm-daily
```

## 恢复 VMInstance

你既可以**原地恢复** VMInstance（回滚正在运行的虚拟机），也可以**从零恢复**（在虚拟机及其磁盘已被删除后重建）。VMInstance 备份包含所有已挂载的 VMDisk 卷及其数据。

首先，查找要用于恢复的 Backup 对象：

```bash
kubectl get backups -n tenant-user
```

示例输出：

```
NAME            AGE
my-vm-backup    2h
```

创建一个引用该 Backup 的 RestoreJob：

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: restore-my-vm
  namespace: tenant-user
spec:
  backupRef:
    name: my-vm-backup
```

应用配置并查看进度：

```bash
kubectl apply -f restorejob.yaml
kubectl get restorejobs -n tenant-user
kubectl describe restorejob restore-my-vm -n tenant-user
```

{{% alert color="info" %}}
恢复控制器会自动按步骤准备环境：

- **挂起 HelmReleases**：暂停 VMInstance 及其 VMDisk 对应的 HelmRelease，防止 Flux 产生干扰。
- **停止虚拟机**：设置 `runStrategy=Halted` 并等待 VMI 优雅关机。
- **重命名现有 PVC**：将其重命名为 `<name>-orig-<hash>`，以便 Velero 从备份创建全新 PVC。原有 PVC 会被保留，以备需要排查时查看。
- **删除 DataVolume**：避免重命名后 CDI 重新创建 PVC。
{{% /alert %}}


RestoreJob 会依次经历 `Pending` → `Running` → `Succeeded`（或 `Failed`）状态。成功后，VMInstance 及其 VMDisk 将恢复至备份时记录的状态。

### 恢复后验证

RestoreJob 成功后，验证虚拟机确实已正常运行：

```bash
# Check that the VMInstance and VMDisk are Ready
kubectl get vminstances,vmdisks -n tenant-user

# Verify the VirtualMachineInstance is running (not just the CR)
kubectl get vmi -n tenant-user

# Verify SSH access
virtctl ssh -i ~/.ssh/my-key -l ubuntu vmi/vm-instance-my-vm -n tenant-user -c "ip a"
```

确认恢复成功且虚拟机运行正常后，可以删除包含原始数据的 `*-orig-*` PVC 以释放存储空间：

{{% alert color="warning" %}}
在确认恢复后的虚拟机完全正常之前，请勿删除 `*-orig-*` PVC。如果恢复过程中出现异常，这些 PVC 是手动抢救数据的最后保障。
{{% /alert %}}

```bash
# List the -orig PVCs
kubectl get pvc -n tenant-user | grep -- '-orig-'

# Delete them when no longer needed (replace with actual PVC names from the list above)
kubectl delete pvc -n tenant-user <name>-orig-<hash>
```

## 原地恢复 VMDisk

如果只想恢复单个 VMDisk 而不修改虚拟机配置，可按以下步骤操作。

{{% alert color="warning" %}}
Velero 在恢复时会跳过已存在的 DataVolume。要从备份恢复实际磁盘内容，请先删除该 DataVolume：

```bash
kubectl delete datavolume vm-disk-my-disk -n tenant-user
```

随后 RestoreJob 会重新创建它并从备份存储下载磁盘数据。
{{% /alert %}}

```bash
kubectl get backups -n tenant-user
```

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: restore-my-disk
  namespace: tenant-user
spec:
  backupRef:
    name: my-disk-backup
```

应用配置并检查状态：

```bash
kubectl apply -f restorejob-disk.yaml
kubectl get restorejobs -n tenant-user
kubectl describe restorejob restore-my-disk -n tenant-user
```

## 故障排查

如果 BackupJob 或 RestoreJob 最终进入 `Failed` 阶段，请查看其状态中的 `message` 字段：

```bash
kubectl get backupjob my-vm-backup -n tenant-user -o jsonpath='{.status.message}'
kubectl get restorejob restore-my-vm -n tenant-user -o jsonpath='{.status.message}'
```

如需更底层的详细信息，可查看管理集群中的 Velero 日志：

```bash
kubectl logs -n cozy-velero -l app.kubernetes.io/name=velero --tail=100
```

### 修复 SSH 访问（恢复后 cloud-init MAC 地址不匹配）

{{% alert color="info" %}}
恢复控制器会自动尝试通过向恢复后的 VirtualMachine 打补丁写入原始注解，以保留虚拟机在备份时的 **OVN IP 和 MAC 地址**。如果这一步失败，你可以从 `Backup .status.underlyingResources` 中手动提取原始 IP/MAC 并重新分配。
{{% /alert %}}

恢复 VMInstance 后，客户机操作系统可能会失去网络连接。这一问题常见于 **Ubuntu Server**：cloud-init 生成的 netplan 配置会绑定到旧虚拟机的 MAC 地址；恢复后，虚拟机获得了带有新 MAC 地址的虚拟网卡，但客户机操作系统内仍保留着绑定旧 MAC 的 netplan 配置，导致网络接口始终无法正确配置。其他不将网络配置绑定到特定 MAC 地址的操作系统通常不会受此影响。

要解决此问题，请更新 VMInstance 规格中的 `cloudInitSeed` 字段并重启虚拟机。修改种子值会生成新的 SMBIOS UUID，使 cloud-init 将该虚拟机视为新实例，从而使用正确的 MAC 地址重新执行网络配置。

```bash
# Set a new cloudInitSeed value (any string different from the current one)
kubectl patch vminstance my-vm -n tenant-user --type merge \
  -p '{"spec":{"cloudInitSeed":"reseed1"}}'

# Wait for the VMInstance to reconcile
kubectl wait vminstance/my-vm -n tenant-user --for=condition=Ready --timeout=180s

# Restart the VM so the new seed takes effect
virtctl restart vm-instance-my-vm -n tenant-user
```

重启完成后，验证虚拟机的网络连接：

```bash
# Check that the VMI is running
kubectl get vmi -n tenant-user

# Verify SSH access
virtctl ssh -i ~/.ssh/my-key -l ubuntu vmi/vm-instance-my-vm -n tenant-user -c "ip a"
```

{{% alert color="info" %}}
如果日后需要再次修改种子值（例如在另一次恢复之后），请每次都使用不同的值（例如 `reseed2`、`reseed3` 等）。
{{% /alert %}}
