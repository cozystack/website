---
title: 使用 Velero 插件进行备份
linkTitle: 使用 Velero 插件进行备份
description: 在租户 Kubernetes 集群中启用 Velero 插件，将其指向 SeaweedFS 存储桶，并备份和恢复工作负载。
weight: 60
source_digest: sha256:335ff3cc7b5c3530bc404072679c8f0db9e280d4256359f535ea0931f23f2425
l10n: mt
translation_review: auto-reviewed
---

[托管 Kubernetes](/docs/v1.7/kubernetes/) 应用的 `velero` 插件会在租户 Kubernetes 集群中安装 [Velero](https://velero.io/)。结合租户 [Bucket](/docs/v1.7/operations/services/object-storage/buckets/)，租户用户可以将工作负载备份到 S3 并在之后进行恢复。

{{% alert color="info" %}}
本指南适用于**租户侧**的 Velero 插件，该插件运行在租户 Kubernetes 集群内部，由租户用户操作。

如需了解集群管理员在管理集群上备份 `VMInstance`/`VMDisk` 资源所使用的平台级 Velero，请参见[备份类](/docs/v1.7/operations/services/backup-classes/)。
{{% /alert %}}

## 插件安装内容

当 `Kubernetes` 资源上的 `spec.addons.velero.enabled` 设为 `true` 时，Cozystack 会将 Velero 部署到租户集群的 `cozy-velero` 命名空间中。该 Chart 将上游 `vmware-tanzu/velero` Chart 包装为子 Chart，并预先配置了 AWS S3 插件、KubeVirt 插件、节点代理（文件系统备份）以及 CSI 功能（`features: EnableCSI`）。每个租户集群均自带 `kubevirt-snapshots` `VolumeSnapshotClass`（驱动为 `csi.kubevirt.io`），并已为 Velero 的 CSI 插件打好标签，因此卷快照可开箱即用。

默认安装不会创建 `BackupStorageLocation`。你需要通过 `valuesOverride` 提供一个存储位置——通常指向位于你租户中的 SeaweedFS `Bucket`。

## 前置条件

- 租户已启用 SeaweedFS（`spec.seaweedfs: true`）。请参见[对象存储](/docs/v1.7/operations/services/object-storage/)。
- 本地已安装 [`velero` CLI](https://velero.io/docs/v1.17/basic-install/#install-the-cli)。
- 拥有管理集群中租户命名空间的管理员权限（用于创建 `Bucket` 和 `Kubernetes` 资源），并能获取生成的 kubeconfig。

## 1. 创建用于备份的存储桶

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Bucket
metadata:
  name: velero-backups
  namespace: tenant-example
spec:
  users:
    velero: {}
```

Cozystack 会创建一个名为 `bucket-<bucket-name>-<user>-credentials` 的凭据 Secret，包含 `accessKey`、`secretKey`、`endpoint` 和 `bucketName` 字段。读取这些值以填入插件配置：

```bash
NS=tenant-example
SECRET=bucket-velero-backups-velero-credentials

BUCKET_NAME=$(kubectl get secret "$SECRET" -n "$NS" -o jsonpath='{.data.bucketName}' | base64 -d)
ACCESS_KEY=$(kubectl get secret "$SECRET" -n "$NS" -o jsonpath='{.data.accessKey}' | base64 -d)
SECRET_KEY=$(kubectl get secret "$SECRET" -n "$NS" -o jsonpath='{.data.secretKey}' | base64 -d)
ENDPOINT=$(kubectl get secret "$SECRET" -n "$NS" -o jsonpath='{.data.endpoint}' | base64 -d)
echo "$BUCKET_NAME / https://$ENDPOINT"
```

`endpoint` 仅包含主机名——Velero 需要使用 `https://$ENDPOINT` 作为 S3 URL。

## 2. 部署启用了 Velero 插件的租户集群

{{% alert color="warning" %}}
该插件 Chart 将上游 Velero Chart **作为子 Chart 嵌套在 `velero` 键下**。覆盖值**必须**嵌套在 `velero:` 下——直接放在顶层（例如 `valuesOverride.configuration.backupStorageLocation`）会被静默忽略。
{{% /alert %}}

使用上一步获取的值渲染并应用 `Kubernetes` 清单：

```bash
cat <<EOF | kubectl apply -f -
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: my-cluster
  namespace: $NS
spec:
  host: my-cluster.tenant-example.cozystack.example.com
  addons:
    velero:
      enabled: true
      valuesOverride:
        velero:
          credentials:
            useSecret: true
            secretContents:
              cloud: |
                [default]
                aws_access_key_id=$ACCESS_KEY
                aws_secret_access_key=$SECRET_KEY
          configuration:
            backupStorageLocation:
              - name: default
                provider: aws
                bucket: $BUCKET_NAME
                default: true
                config:
                  region: us-east-1
                  s3ForcePathStyle: "true"
                  s3Url: https://$ENDPOINT
            volumeSnapshotLocation:
              - name: default
                provider: aws
                config:
                  region: us-east-1
EOF
```

集群达到 `Ready` 状态后，获取其 kubeconfig 并将当前 Shell 指向该集群：

```bash
kubectl get secret -n "$NS" kubernetes-my-cluster-admin-kubeconfig \
  -o go-template='{{ printf "%s\n" (index .data "admin.conf" | base64decode) }}' \
  > my-cluster-kubeconfig
export KUBECONFIG=$PWD/my-cluster-kubeconfig
```

后续步骤均在**租户**集群中执行。

## 3. 验证 Velero 正在运行

```bash
kubectl -n cozy-velero get deploy
velero -n cozy-velero backup-location get
```

预期输出：

```text
NAME      STATUS      PROVIDER   BUCKET                                            ACCESS MODE   DEFAULT
default   Available   aws        bucket-91bbb59f-30ba-46fe-9a44-535d8332a464       ReadWrite     true
```

`STATUS: Available` 表示 Velero 已成功连接到存储桶。

## 4. 备份命名空间

创建一个示例工作负载（如果已有需要备份的工作负载可跳过）：

```bash
kubectl create namespace demo
kubectl -n demo create configmap demo-cm \
  --from-literal=marker=backup-restore-validation
```

执行备份：

```bash
velero -n cozy-velero backup create demo-1 \
  --include-namespaces demo --snapshot-move-data
velero -n cozy-velero backup describe demo-1 --details
```

`--snapshot-move-data` 会将 CSI 快照数据上传至存储桶，使备份自包含——恢复时不再需要访问源 PV。

等待状态变为 `Phase: Completed`。

## 5. 从备份恢复

通过删除命名空间模拟故障，然后从备份恢复：

```bash
kubectl delete namespace demo
velero -n cozy-velero restore create demo-1-restore \
  --from-backup demo-1
velero -n cozy-velero restore describe demo-1-restore --details
```

恢复达到 `Phase: Completed` 后，命名空间及其中的对象将被重新创建。验证结果：

```bash
kubectl -n demo get all,configmaps
```

同样的模式也适用于恢复到**另一个**租户 Kubernetes 集群——将第二个集群通过相同的 `addons.velero.valuesOverride` 指向同一个存储桶，待存储桶同步触发后（默认间隔为一分钟），在第二个集群中运行 `velero backup get` 即可看到 `demo-1`。关于跨集群恢复的注意事项，请参见上游[迁移场景](https://velero.io/docs/v1.17/migration-case/)。

## 相关文档

- [托管 Kubernetes——`addons.velero` 参数](/docs/v1.7/kubernetes/#parameters)
- [存储桶与用户](/docs/v1.7/operations/services/object-storage/buckets/)
- [备份类（平台管理员）](/docs/v1.7/operations/services/backup-classes/)
