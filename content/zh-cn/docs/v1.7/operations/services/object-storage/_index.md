---
title: 对象存储
linkTitle: 对象存储
description: 在 Cozystack 中使用 SeaweedFS 和 COSI 提供兼容 S3 的对象存储
weight: 10
source_digest: sha256:1e6542e316b67c9d4a2cadb854708dbc54422ef2e7b3a8d1b0b99a2af9ce8c02
l10n: mt
translation_review: auto-reviewed
---

Cozystack 基于 [SeaweedFS](https://github.com/seaweedfs/seaweedfs) 和 [SeaweedFS COSI Driver](https://github.com/seaweedfs/seaweedfs-cosi-driver/) 提供兼容 S3 的对象存储。

## 工作原理

Cozystack 中的对象存储由以下几个层次构成：

1. **SeaweedFS** 作为集群服务运行在租户命名空间中，提供 S3 后端。
2. **存储池（Storage pools）**（可选）按磁盘类型（SSD、HDD、NVMe）划分卷服务器，每个存储池会创建各自独立的一组 COSI 资源。
3. **BucketClass** 定义存储桶的置备方式。每个存储池会创建一个标准 BucketClass 和一个 `-lock` BucketClass（用于对象锁定）。
4. **BucketAccessClass** 定义凭据策略：读写和只读。
5. **Bucket** 是面向用户的资源，用于从 BucketClass 申请存储，并通过 BucketAccess 为每个用户创建凭据。

```text
SeaweedFS Cluster
  └── Storage Pool "ssd" (diskType: ssd)
  │     ├── BucketClass:       tenant-seaweedfs-ssd
  │     ├── BucketClass:       tenant-seaweedfs-ssd-lock
  │     ├── BucketAccessClass: tenant-seaweedfs-ssd          (readwrite)
  │     └── BucketAccessClass: tenant-seaweedfs-ssd-readonly (readonly)
  └── Storage Pool "hdd" (diskType: hdd)
        ├── BucketClass:       tenant-seaweedfs-hdd
        ├── ...
```

## 指南

- [存储池](/docs/v1.7/operations/services/object-storage/storage-pools/)——配置 SeaweedFS 存储池以实现分层存储
- [存储桶](/docs/v1.7/operations/services/object-storage/buckets/)——创建存储桶并管理用户凭据

## 参考

- [SeaweedFS 服务参考](/docs/v1.7/operations/services/seaweedfs/)——SeaweedFS 软件包自动生成的参数表
- [SeaweedFS 多数据中心配置](/docs/v1.7/operations/stretched/seaweedfs-multidc/)——跨多个数据中心部署 SeaweedFS
