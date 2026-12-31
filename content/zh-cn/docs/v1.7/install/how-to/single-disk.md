---
title: 如何在单磁盘机器上安装 Talos
linkTitle: 在单磁盘上安装
description: 如何在单磁盘机器上安装 Talos，并在系统盘上划出空间供用户存储使用
weight: 100
aliases:
- /docs/v1.7/operations/faq/single-disk-installation
source_digest: sha256:c6933e8370d3d809a5364e356a8efa8b526f743e9ecdf11673a4b39a77970644
l10n: mt
translation_review: auto-reviewed
---

默认的 Talos 配置假定每个节点拥有一块主盘和一块从盘，分别用于系统存储和用户存储。
不过，也可以仅使用单块磁盘，并从中划出空间供用户存储使用。

此配置必须在首次执行 [`talosctl apply`](/docs/v1.7/install/kubernetes/talosctl/#3-apply-node-configuration) 或 [`talm apply`](/docs/v1.7/install/kubernetes/talm/#41-apply-configuration-files)（即带有 `-i` 或 `--insecure` 参数的那一次）时应用。
节点初始化完成后再应用此变更将不会生效。

使用 `talosctl` 时，将以下内容追加到 `patch.yaml` 中：

```yaml
---
apiVersion: v1alpha1
kind: VolumeConfig
name: EPHEMERAL
provisioning:
  minSize: 70GiB

---
apiVersion: v1alpha1
kind: UserVolumeConfig
name: data-storage
provisioning:
  diskSelector:
    match: disk.transport == 'nvme'
  minSize: 400GiB
```

使用 `talm` 时，将相同内容追加到第一个节点配置文件（例如 `nodes/node1.yaml`）末尾。

更多详情请参阅 Talos 文档：https://www.talos.dev/{{< version-pin "talos_minor" >}}/talos-guides/configuration/disk-management/。

应用配置后，清空 `data-storage` 分区：

```bash
kubectl -n kube-system debug -it --profile sysadmin --image=alpine node/node1

apk add util-linux

umount /dev/nvme0n1p6 ### The partition allocated for user storage
rm -rf /host/var/mnt/data-storage
wipefs -a /dev/nvme0n1p6
exit
```

存储准备就绪后，将新分区添加到 LINSTOR：
```bash
linstor ps cdp zfs node1 nvme0n1p6 --pool-name data --storage-pool data1
```

检查结果：
```bash
linstor sp l
```

输出将与以下示例类似：

```text
+---------------------------------------------------------------------------------------------------------------------------------------+
| StoragePool          | Node  | Driver   | PoolName | FreeCapacity | TotalCapacity | CanSnapshots | State | SharedName                 |
|=======================================================================================================================================|
| DfltDisklessStorPool | node1 | DISKLESS |          |              |               | False        | Ok    | node1;DfltDisklessStorPool |
| data                 | node1 | ZFS      | data     |   351.46 GiB |       476 GiB | True         | Ok    | node1;data                 |
| data1                | node1 | ZFS      | data     |   378.93 GiB |       412 GiB | True         | Ok    | node1;data1                |
```
