---
title: 在 Cozystack 中使用 NFS 共享
linkTitle: 使用 NFS
description: 配置可选模块 `nfs-driver`，在 Cozystack 中通过 NFS 共享申请卷
weight: 30
aliases:
- /docs/v1.7/operations/storage/nfs
source_digest: sha256:df6b577fabeb51262753f04be26e1855699583195eb54d5a7a3f8dce346d8db1
l10n: mt
translation_review: auto-reviewed
---

## 启用 NFS 驱动

在 [平台 Package](/docs/v1.7/operations/configuration/platform-package/) 的 `bundles.enabledPackages` 中添加 `cozystack.nfs-driver`：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/bundles/enabledPackages/-", "value": "cozystack.nfs-driver"}]'
```

等待一分钟让平台 chart 完成调谐，然后验证 HelmRelease 是否已创建：

```bash
kubectl get helmrelease --namespace cozy-nfs-driver nfs-driver
```

## 导出共享目录

```bash
apt install nfs-server
mkdir /data
chmod 777 /data
echo '/data *(rw,sync,no_subtree_check)' >> /etc/exports
exportfs -a
```

## 配置连接

```yaml
---
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: nfs
provisioner: nfs.csi.k8s.io
parameters:
  server: 10.244.57.210
  share: /data
reclaimPolicy: Delete
volumeBindingMode: Immediate
allowVolumeExpansion: true
mountOptions:
  - nfsvers=4.1
```


## 申请卷

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: task-pv-claim
spec:
  storageClassName: nfs
  accessModes:
    - ReadWriteMany
  resources:
    requests:
      storage: 3Gi
```
