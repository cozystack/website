---
title: 存储池
linkTitle: 存储池
description: 配置 SeaweedFS 存储池以实现分层对象存储
weight: 10
source_digest: sha256:134a71020f1af068b4425e6fb1ff039c6c66ec7b55da898585f115f6878f6b3b
l10n: mt
translation_review: auto-reviewed
---

存储池（Storage pools）允许你按磁盘类型划分 SeaweedFS 卷服务器。
每个存储池都会创建一个带有 SeaweedFS `diskType` 标记的独立 Volume StatefulSet，以及一组对应的 COSI 资源（BucketClass 和 BucketAccessClass）供存储桶引用。

## 何时使用存储池

当集群拥有不同性能层级的存储、且希望控制各个存储桶使用哪一层级时，请使用存储池。
例如，你可以使用高速 NVMe 磁盘存放热数据，使用大容量 HDD 磁盘存放归档存储。

如果所有卷服务器都使用同一种存储，则不需要存储池——默认 BucketClass 即可满足需求。

## 在租户（Tenant）上启用 SeaweedFS

配置存储池前，先在租户上启用 SeaweedFS：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '{
  "spec":{
    "seaweedfs": true
  }
}'
```

等待 SeaweedFS HelmRelease 就绪：

```bash
kubectl -n tenant-root get hr seaweedfs
```

预期输出：

```console
NAME        AGE   READY   STATUS
seaweedfs   2m    True    Helm upgrade succeeded for release tenant-root/seaweedfs.v1 with chart seaweedfs@...
```

## 存储池配置

SeaweedFS 运行后，对其 HelmRelease 执行 patch 以添加存储池：

```bash
kubectl patch -n tenant-root helmreleases.helm.toolkit.fluxcd.io seaweedfs --type=merge -p '{
  "spec":{
    "values":{
      "volume":{
        "pools":{
          "ssd":{
            "diskType": "ssd",
            "size": "50Gi",
            "storageClass": "local-nvme"
          },
          "hdd":{
            "diskType": "hdd",
            "size": "500Gi",
            "storageClass": "local-hdd",
            "replicas": 3
          }
        }
      }
    }
  }
}'
```

等效的完整资源定义如下：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: SeaweedFS
metadata:
  name: seaweedfs
  namespace: tenant-example
spec:
  host: s3.example.com
  topology: Simple
  volume:
    replicas: 2
    size: 100Gi
    pools:
      ssd:
        diskType: ssd
        size: 50Gi
        storageClass: local-nvme
      hdd:
        diskType: hdd
        size: 500Gi
        storageClass: local-hdd
        replicas: 3
```

### 存储池参数

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `diskType` | 是 | SeaweedFS 磁盘类型标记（小写字母数字，例如 `ssd`、`hdd`、`nvme`） |
| `replicas` | 否 | 卷服务器副本数。默认为 `volume.replicas` |
| `size` | 否 | 每个副本的 PVC 大小。默认为 `volume.size` |
| `storageClass` | 否 | PVC 使用的 Kubernetes StorageClass。默认为 `volume.storageClass` |
| `resources` | 否 | 显式 CPU/内存限制。默认为 `volume.resources` |
| `resourcesPreset` | 否 | 省略 `resources` 时使用的规格预设。默认为 `volume.resourcesPreset` |

### 命名规则

存储池名称必须是合法的 DNS 标签（小写字母、数字、连字符）。以下后缀为保留名称，不得用作存储池名：

- 以 `-lock` 结尾的名称（保留给对象锁定 BucketClass）
- 以 `-readonly` 结尾的名称（保留给只读 BucketAccessClass）

## 每个存储池创建的 COSI 资源

每个存储池会自动创建四个 COSI 资源：

| 资源 | 命名模式 | 用途 |
| --- | --- | --- |
| BucketClass | `{namespace}-{pool}` | 标准存储桶置备 |
| BucketClass | `{namespace}-{pool}-lock` | 启用对象锁定的存储桶置备 |
| BucketAccessClass | `{namespace}-{pool}` | 读写凭据 |
| BucketAccessClass | `{namespace}-{pool}-readonly` | 只读凭据 |

例如，命名空间 `tenant-example` 中名为 `ssd` 的存储池会创建：

- BucketClass `tenant-example-ssd`
- BucketClass `tenant-example-ssd-lock`
- BucketAccessClass `tenant-example-ssd`
- BucketAccessClass `tenant-example-ssd-readonly`

{{< note >}}
系统始终会仅以命名空间名称创建一组默认（非池化）COSI 资源（例如 `tenant-example`、`tenant-example-lock`）。
它们对应于使用顶层 `volume.diskType` 设置运行的卷服务器。
{{< /note >}}

## 在 MultiZone 拓扑中使用存储池

在 MultiZone 拓扑下，存储池在 `volume.zones[zone].pools` 下按可用区定义。

### 可用区参数

除存储池外，每个可用区还接受以下参数：

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `replicas` | 否 | 该可用区中的卷服务器副本数。默认为 `volume.replicas` |
| `size` | 否 | 每个副本的 PVC 大小。默认为 `volume.size` |
| `storageClass` | 否 | PVC 使用的 Kubernetes StorageClass。默认为 `volume.storageClass` |
| `dataCenter` | 否 | SeaweedFS 数据中心名称。默认为可用区键名（例如 `dc1` 可用区默认为 `dataCenter: dc1`） |
| `nodeSelector` | 否 | 用于调度卷服务器 Pod 的 YAML nodeSelector。默认为 `topology.kubernetes.io/zone: <zoneName>` |
| `pools` | 否 | 该可用区的存储池映射，结构与 `volume.pools` 相同 |

### 示例

对 SeaweedFS HelmRelease 执行 patch，按可用区添加存储池：

```bash
kubectl patch -n tenant-example helmreleases.helm.toolkit.fluxcd.io seaweedfs --type=merge -p '{
  "spec":{
    "values":{
      "volume":{
        "zones":{
          "dc1":{
            "pools":{
              "ssd":{"diskType": "ssd", "size": "50Gi"},
              "hdd":{"diskType": "hdd", "size": "500Gi"}
            }
          },
          "dc2":{
            "pools":{
              "ssd":{"diskType": "ssd", "size": "50Gi"},
              "hdd":{"diskType": "hdd", "size": "500Gi"}
            }
          }
        }
      }
    }
  }
}'
```

在此示例中，可用区 `dc1` 会自动获得 `dataCenter: dc1` 和 `nodeSelector: {topology.kubernetes.io/zone: dc1}`。

如需覆盖这些默认值，请显式指定：

```yaml
volume:
  zones:
    us-east-1a:
      dataCenter: us-east
      nodeSelector:
        topology.kubernetes.io/zone: us-east-1a
        node.kubernetes.io/instance-type: storage-optimized
      pools:
        ssd:
          diskType: ssd
          size: 50Gi
```

带显式可用区设置的等效完整资源如下：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: SeaweedFS
metadata:
  name: seaweedfs
  namespace: tenant-example
spec:
  host: s3.example.com
  topology: MultiZone
  volume:
    replicas: 2
    size: 100Gi
    zones:
      dc1:
        pools:
          ssd:
            diskType: ssd
            size: 50Gi
          hdd:
            diskType: hdd
            size: 500Gi
      dc2:
        pools:
          ssd:
            diskType: ssd
            size: 50Gi
          hdd:
            diskType: hdd
            size: 500Gi
```

每个“可用区 + 存储池”组合都会创建各自独立的 Volume StatefulSet。
在此示例中，会创建四个 StatefulSet：`seaweedfs-volume-dc1-ssd`、`seaweedfs-volume-dc1-hdd`、`seaweedfs-volume-dc2-ssd` 和 `seaweedfs-volume-dc2-hdd`。

COSI 资源会跨可用区去重——如果 `dc1` 和 `dc2` 都定义了同为 `ssd` 且 `diskType` 相同的存储池，只会创建一组 BucketClass / BucketAccessClass 资源。

{{< alert color="warning" >}}
在 MultiZone 拓扑中不允许使用顶层 `volume.pools`，请在每个可用区内定义存储池。
{{< /alert >}}

## 验证

部署带存储池的 SeaweedFS 后，验证已创建的资源：

```bash
# Check that volume server StatefulSets were created for each pool
kubectl get statefulset -n tenant-example -l app.kubernetes.io/name=seaweedfs

# Check BucketClasses
kubectl get bucketclass

# Check BucketAccessClasses
kubectl get bucketaccessclass
```

你应该能看到与每个存储池名称对应的 BucketClass 和 BucketAccessClass 资源。

## 相关文档

- [存储桶](/docs/v1.7/operations/services/object-storage/buckets/)——创建指向特定存储池的存储桶
- [SeaweedFS 服务参考](/docs/v1.7/operations/services/seaweedfs/)——完整参数参考
- [SeaweedFS 多数据中心配置](/docs/v1.7/operations/stretched/seaweedfs-multidc/)——多数据中心部署指南
