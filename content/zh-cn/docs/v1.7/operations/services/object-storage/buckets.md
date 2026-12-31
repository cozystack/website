---
title: 存储桶与用户
linkTitle: 存储桶
description: 创建 S3 存储桶并管理用户凭据
weight: 20
source_digest: sha256:b38f7d511f73e23bcf82d19a8eab63c44f7ca841dfa50324112bda00759b7d82
l10n: mt
translation_review: auto-reviewed
---

Bucket 应用通过 COSI 创建 S3 存储桶，并以 Kubernetes Secret 的形式为每个用户置备凭据。

## 创建存储桶

最简存储桶配置使用默认的 BucketClass，且不创建任何用户：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: my-bucket
  namespace: tenant-example
spec: {}
```

这会基于默认的 BucketClass（`tenant-example`）置备一个 BucketClaim。
要让存储桶可用，请至少添加一个用户（参见下文[用户](#users)）。

## 选择存储池

如果你的 SeaweedFS 实例定义了[存储池](/docs/v1.7/operations/services/object-storage/storage-pools/)，可通过 `storagePool` 字段指定目标存储池：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: my-bucket
  namespace: tenant-example
spec:
  storagePool: ssd
```

这会基于 `tenant-example-ssd` BucketClass 置备 BucketClaim。

当 `storagePool` 为空（默认）时，存储桶使用默认 BucketClass。

## 对象锁定

要创建启用对象锁定的存储桶，请设置 `locking: true`：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: my-bucket
  namespace: tenant-example
spec:
  storagePool: ssd
  locking: true
```

这会基于 `-lock` BucketClass（例如 `tenant-example-ssd-lock`）置备 BucketClaim。
启用锁定的 BucketClass 使用 `Retain` 删除策略，并配置带有默认保留期的 COMPLIANCE 模式对象锁定。

{{< note >}}
存储桶创建后无法启用或禁用对象锁定。如需更改该设置，请创建新的存储桶。
{{< /note >}}

## 用户 {#users}

`users` 映射用于为存储桶定义具名 S3 用户。
每个条目都会创建一个 COSI BucketAccess 资源以及对应的包含 S3 凭据的 Kubernetes Secret。

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: my-bucket
  namespace: tenant-example
spec:
  storagePool: ssd
  users:
    admin: {}
    reader:
      readonly: true
```

这会创建两个用户：

| 用户 | 权限 | 使用的 BucketAccessClass | Secret 名称 |
| --- | --- | --- | --- |
| `admin` | 读写 | `tenant-example-ssd` | `my-bucket-admin` |
| `reader` | 只读 | `tenant-example-ssd-readonly` | `my-bucket-reader` |

### 用户参数

| 参数 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `readonly` | `bool` | `false` | 设为 `true` 时，使用 `-readonly` BucketAccessClass 置备凭据 |

### 获取凭据

每个用户会在同一命名空间中获得一个名为 `{bucket-name}-{username}` 的 Kubernetes Secret。
该 Secret 包含由 COSI 驱动置备的 S3 凭据：

```bash
kubectl get secret my-bucket-admin -n tenant-example -o yaml
```

该 Secret 包含配置 S3 客户端所需的字段（端点、访问密钥、秘密密钥）。
具体字段名称取决于 COSI 驱动的实现。

### 轮换凭据

存储桶用户凭据（访问密钥和秘密密钥）在首次创建用户时一次性生成，无法就地更新。
要轮换某个用户的凭据，请先将其从 `users` 映射中移除并应用，然后再重新添加并应用：

```yaml
# Step 1: remove the user to delete existing credentials
spec:
  users: {}
```

```yaml
# Step 2: re-add the user to provision a fresh set of credentials
spec:
  users:
    admin: {}
```

{{< warning >}}
在第 1 步和第 2 步之间，使用旧凭据的所有应用都将失去访问权限。
第 2 步完成后，请及时使用 Secret 中的新凭据更新你的应用。
{{< /warning >}}

## BucketClass 选择逻辑

BucketClass 名称由三部分组成：

```text
{seaweedfs-namespace}[-{storagePool}][-lock]
```

| storagePool | locking | 使用的 BucketClass |
| --- | --- | --- |
| *（空）* | `false` | `tenant-example` |
| *（空）* | `true` | `tenant-example-lock` |
| `ssd` | `false` | `tenant-example-ssd` |
| `ssd` | `true` | `tenant-example-ssd-lock` |

同理，BucketAccessClass 的组成规则为：

```text
{seaweedfs-namespace}[-{storagePool}][-readonly]
```

## 完整示例

在 `ssd` 存储池上部署一个带有 1 个管理员用户和 1 个只读用户的存储桶：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: media-assets
  namespace: tenant-example
spec:
  storagePool: ssd
  locking: false
  users:
    app:
      readonly: false
    backup-reader:
      readonly: true
```

存储桶置备完成后，提取凭据：

```bash
# Read-write credentials for the "app" user
kubectl get secret media-assets-app -n tenant-example \
  -o jsonpath='{.data}' | jq 'map_values(@base64d)'

# Read-only credentials for the "backup-reader" user
kubectl get secret media-assets-backup-reader -n tenant-example \
  -o jsonpath='{.data}' | jq 'map_values(@base64d)'
```

## 相关文档

- [存储池](/docs/v1.7/operations/services/object-storage/storage-pools/)——配置分层存储以供选择存储池
- [SeaweedFS 服务参考](/docs/v1.7/operations/services/seaweedfs/)——完整参数参考
