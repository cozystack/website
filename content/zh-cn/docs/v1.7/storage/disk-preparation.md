---
title: 为 LINSTOR 存储池准备磁盘
linkTitle: 磁盘准备
description: 如何清理磁盘元数据并为 LINSTOR 准备物理存储
weight: 5
aliases:
- /docs/operations/storage/disk-preparation
source_digest: sha256:2b4675437dca46d2d45e104feb5af9da768675d9a9aa387bc77624abec4331af
l10n: mt
translation_review: auto-reviewed
---

本指南介绍当物理磁盘残留旧元数据导致无法被自动识别时，如何清理并准备磁盘以供 LINSTOR 使用。

## 问题描述

在新节点或复用节点上配置存储时，物理磁盘可能残留先前安装遗留下来的数据：

- RAID 超级块
- 分区表
- LVM 签名
- 文件系统元数据

这些旧元数据会阻止 LINSTOR 将磁盘识别为可用存储。

### 现象

1. `linstor physical-storage list` 输出为空或缺少部分磁盘
2. 磁盘显示非预期的文件系统类型（例如 `linux_raid_member`）
3. 存储池列表仅显示 `DfltDisklessStorPool`，没有实际存储池

## 诊断排查

### 设置 LINSTOR 别名

为了更方便地执行 LINSTOR 命令，先设置一个别名：

```bash
alias linstor='kubectl exec -n cozy-linstor deploy/linstor-controller -- linstor'
```

### 检查 LINSTOR 节点

列出节点并检查其就绪状态：
```bash
linstor node list
```

正常情况下，所有节点都应处于 `Online` 状态。

### 检查存储池

查看当前存储池：
```bash
linstor storage-pool list
```

### 检查可用物理存储

查看 LINSTOR 可识别的物理磁盘：
```bash
linstor physical-storage list
```

如果该命令输出为空或缺少预期的磁盘，说明磁盘很可能残留有旧元数据，需要进行擦除。

### 检查节点上的磁盘状态

通过 Satellite Pod 检查特定节点上的磁盘状态：
```bash
# List LINSTOR satellite pods
kubectl get pod -n cozy-linstor -l app.kubernetes.io/component=linstor-satellite

# Check disk state
kubectl exec -n cozy-linstor <satellite-pod-name> -c linstor-satellite -- \
  lsblk -f
```

干净磁盘的预期输出中不应包含 `FSTYPE`：
```
NAME    FSTYPE LABEL UUID MOUNTPOINT
nvme0n1
nvme1n1
```

如果看到 `linux_raid_member`、`LVM2_member` 或其他文件系统类型，则需要对磁盘执行擦除操作。

## 解决方案：擦除磁盘元数据

{{< alert color="warning" >}}
**警告**：擦除磁盘会销毁指定设备上的所有数据。
请仅擦除**未用于**操作系统或 Talos 安装的磁盘。
{{< /alert >}}

### 步骤 1：确认系统盘

擦除前，先确认哪块磁盘安装了 Talos。
在 `nodes/<node-name>.yaml` 中查看你的 Talos 配置：

```yaml
# In nodes/<node-name>.yaml
machine:
  install:
    disk: /dev/sda  # This disk should NOT be wiped
```

系统盘通常是 `/dev/sda`、`/dev/vda` 或类似设备。

### 步骤 2：定位节点配置

如果你使用 [Talm](/docs/v1.7/install/kubernetes/talm/) 引导了集群，节点配置保存在集群配置目录的 `nodes/*.yaml` 文件中。

每个文件对应一个特定节点（例如 `nodes/node1.yaml`、`nodes/node2.yaml`）。

### 步骤 3：擦除磁盘

列出节点上的所有磁盘：
```bash
talm -f nodes/<node-name>.yaml get disks
```

擦除所有非系统盘：
```bash
talm -f nodes/<node-name>.yaml wipe disk nvme0n1 nvme1n1 nvme2n1 ...
```

{{< note >}}
在一条命令中列出所有需要擦除的磁盘。
切勿包含系统盘（例如安装有 Talos 的 `sda`）。
{{< /note >}}

### 步骤 4：验证磁盘已清理干净

擦除完成后，验证磁盘现已对 LINSTOR 可见：

```bash
linstor physical-storage list
```

此时预期输出应显示你的磁盘：
```
+----------------------------------------------------------------+
| Device    | Size       | Rotational |
|================================================================|
| /dev/nvme0n1 | 3.49 TiB   | False      |
| /dev/nvme1n1 | 3.49 TiB   | False      |
| ...          | ...        | ...        |
+----------------------------------------------------------------+
```

也可以直接在节点上检查：
```bash
kubectl exec -n cozy-linstor <satellite-pod-name> -c linstor-satellite -- \
  lsblk -f
```

清理干净的磁盘应不显示 `FSTYPE`。

## 创建存储池

磁盘清理干净后，即可创建 LINSTOR 存储池。

使用多块磁盘创建 ZFS 存储池：
```bash
linstor physical-storage create-device-pool zfs <node-name> \
  /dev/nvme0n1 /dev/nvme1n1 /dev/nvme2n1 ... \
  --pool-name data \
  --storage-pool data
```

{{< note >}}
请在单条命令中指定所有磁盘，以创建一个统一的 ZFS 存储池。
使用相同的存储池名称多次执行该命令将会失败。
{{< /note >}}

验证存储池是否创建成功：
```bash
linstor storage-pool list
```

预期输出：
```
+-----------------------------------------------------------------------+
| StoragePool | Node  | Driver | PoolName | FreeCapacity | TotalCapacity | State |
|=======================================================================|
| data        | node1 | ZFS    | data     | 47.34 TiB    | 47.62 TiB     | Ok    |
| data        | node2 | ZFS    | data     | 47.34 TiB    | 47.62 TiB     | Ok    |
+-----------------------------------------------------------------------+
```

## 故障排查

### 擦除后磁盘仍显示旧元数据

尝试使用 `ZEROES` 方式进行更彻底的清理：
```bash
talm -f nodes/<node-name>.yaml wipe disk --method ZEROES nvme0n1
```

该方式会向磁盘写入全零，耗时更长，但能确保彻底清除所有元数据。

### 报错 “Zpool name already used”

如果需要重建存储池，请按以下步骤操作：

1. 从 LINSTOR 中删除存储池：
   ```bash
   linstor storage-pool delete <node-name> <pool-name>
   ```

2. 在节点上销毁 ZFS 存储池：
   ```bash
   kubectl exec -n cozy-linstor <satellite-pod-name> -c linstor-satellite -- \
     zpool destroy <pool-name>
   ```

3. 在一条命令中指定所有磁盘重新创建存储池。

### 工作节点权限被拒绝

工作节点可能不允许直接访问 Talos API，请通过 Satellite Pod 检查磁盘状态：
```bash
kubectl exec -n cozy-linstor <satellite-pod-name> -c linstor-satellite -- lsblk -f
```

如果需要在工作节点上擦除磁盘，请确认你的节点配置允许相应访问权限，或联系集群管理员。

## 速查表

| 命令 | 说明 |
|---------|-------------|
| `linstor sp l` | 列出存储池 |
| `linstor ps l` | 列出可用物理存储 |
| `linstor ps cdp zfs <node> <disks> --pool-name <name> --storage-pool <name>` | 创建 ZFS 存储池 |
| `talm -f nodes/<node>.yaml wipe disk <disks>` | 擦除磁盘元数据 |
| `talm -f nodes/<node>.yaml get disks` | 列出节点上的磁盘 |

## 相关文档

- [使用 Talm 引导 Cozystack](/docs/v1.7/install/kubernetes/talm/)
- [为 LINSTOR 配置专用网络](/docs/v1.7/storage/dedicated-network/)
- [在 LINSTOR 中配置 DRBD 重同步控制器](/docs/v1.7/storage/drbd-tuning/)
- [LINSTOR 故障排查](/docs/v1.7/operations/troubleshooting/linstor-controller/)
