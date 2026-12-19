---
title: 在 LINSTOR 上创建加密存储
linkTitle: 加密存储
description: 了解如何使用 LINSTOR 为持久卷配置和使用静态卷加密
weight: 100
aliases:
- /docs/v1.7/operations/storage/disk-encryption
source_digest: sha256:0e4afb750970a25021669bcc13d1bc2b8087f1181f218ada8f131e0671b9d217
l10n: mt
translation_review: auto-reviewed
---

Cozystack 管理员可以通过创建自定义 StorageClass 来启用加密存储。
本指南介绍如何设置加密口令、创建加密存储类以及在应用中使用它。

LINSTOR 使用 [LUKS](https://linbit.com/drbd-user-guide/linstor-guide-1_0-en/#s-linstor-encrypted-volumes) 为持久卷提供静态数据加密。
这确保了存储在磁盘上的数据始终处于加密状态，只有在卷挂载并解锁后才能访问。

## 在 LINSTOR 中配置加密

要开始使用加密功能，先在 LINSTOR 中设置一个加密口令：

```bash
kubectl exec -i -t -n cozy-linstor deploy/linstor-controller -- linstor encryption create-passphrase 
```

{{% alert color="warning" %}}
⚠️ 请妥善保管该口令。<br/>
如果丢失加密口令，所有加密数据都将永久丢失。
{{% /alert %}}

每次重启 LINSTOR Controller 后，都需要重新输入该口令。
使用以下命令输入口令：

```bash
kubectl exec -i -t -n cozy-linstor deploy/linstor-controller -- linstor encryption enter-passphrase
```

## 创建加密存储类

创建一个用于加密存储的 `StorageClass`：

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: local-encrypted
provisioner: linstor.csi.linbit.com
parameters:
  linstor.csi.linbit.com/storagePool: "data"
  linstor.csi.linbit.com/layerList: "luks storage"
  linstor.csi.linbit.com/encryption: "true"
  linstor.csi.linbit.com/allowRemoteVolumeAccess: "false"
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
---
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: replicated-encrypted
provisioner: linstor.csi.linbit.com
parameters:
  linstor.csi.linbit.com/storagePool: "data"
  linstor.csi.linbit.com/autoPlace: "3"
  linstor.csi.linbit.com/layerList: "drbd luks storage"
  linstor.csi.linbit.com/encryption: "true"
  linstor.csi.linbit.com/allowRemoteVolumeAccess: "true"
  property.linstor.csi.linbit.com/DrbdOptions/auto-quorum: suspend-io
  property.linstor.csi.linbit.com/DrbdOptions/Resource/on-no-data-accessible: suspend-io
  property.linstor.csi.linbit.com/DrbdOptions/Resource/on-suspended-primary-outdated: force-secondary
  property.linstor.csi.linbit.com/DrbdOptions/Net/rr-conflict: retry-connect
volumeBindingMode: Immediate
allowVolumeExpansion: true
```

现在，你可以使用该 `StorageClass` 为加密存储创建 `PersistentVolumeClaims`（PVC）。
