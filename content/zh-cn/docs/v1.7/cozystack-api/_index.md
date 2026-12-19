---
title: Cozystack API
description: 用于管理服务与资源的 Cozystack API
weight: 70
aliases:
- /docs/v1.7/development/cozystack-api
source_digest: sha256:d4131cfa6cc1dbac3faacc85cfa86678d720e1ade54aa2d0e22b83767832b441
l10n: mt
translation_review: auto-reviewed
---

## Cozystack API

Cozystack 提供了功能强大的 API，支持使用多种工具部署服务。你可以通过 `kubectl`、Terraform，或者使用 Go 语言以编程方式管理资源。

**学习 Cozystack API 的最佳方式是：**

1. 使用控制面板部署一个应用。
2. 在 Cozystack API 中查看已部署的资源并将其作为参考模板。
3. 参数化并复用该示例资源，通过 API 创建你自己的资源。

## 发现可用资源

你可以使用 `kubectl` 列出所有可用资源：

```bash
# kubectl api-resources | grep apps.cozystack
buckets           apps.cozystack.io/v1alpha1      true      Bucket
clickhouses       apps.cozystack.io/v1alpha1      true      ClickHouse
etcds             apps.cozystack.io/v1alpha1      true      Etcd
foundationdbs     apps.cozystack.io/v1alpha1      true      FoundationDB
harbors           apps.cozystack.io/v1alpha1      true      Harbor
infos             apps.cozystack.io/v1alpha1      true      Info
ingresses         apps.cozystack.io/v1alpha1      true      Ingress
kafkas            apps.cozystack.io/v1alpha1      true      Kafka
kuberneteses      apps.cozystack.io/v1alpha1      true      Kubernetes
mariadbs          apps.cozystack.io/v1alpha1      true      MariaDB
mongodbs          apps.cozystack.io/v1alpha1      true      MongoDB
monitorings       apps.cozystack.io/v1alpha1      true      Monitoring
natses            apps.cozystack.io/v1alpha1      true      NATS
openbaos          apps.cozystack.io/v1alpha1      true      OpenBAO
postgreses        apps.cozystack.io/v1alpha1      true      Postgres
qdrants           apps.cozystack.io/v1alpha1      true      Qdrant
rabbitmqs         apps.cozystack.io/v1alpha1      true      RabbitMQ
redises           apps.cozystack.io/v1alpha1      true      Redis
seaweedfses       apps.cozystack.io/v1alpha1      true      SeaweedFS
tcpbalancers      apps.cozystack.io/v1alpha1      true      TCPBalancer
tenants           apps.cozystack.io/v1alpha1      true      Tenant
virtualprivate    apps.cozystack.io/v1alpha1      true      VirtualPrivateCloud
vmdisks           apps.cozystack.io/v1alpha1      true      VMDisk
vminstances       apps.cozystack.io/v1alpha1      true      VMInstance
vpns              apps.cozystack.io/v1alpha1      true      VPN

```

## 使用 kubectl

在你的租户命名空间中查询指定类型的资源：

```bash
# kubectl get postgreses -n tenant-test
NAME   READY   AGE   VERSION
test   True    46s   0.7.1
```

查看 YAML 输出：

```yaml
# kubectl get postgreses -n tenant-test test -o yaml
apiVersion: apps.cozystack.io/v1alpha1
appVersion: 0.7.1
kind: Postgres
metadata:
  name: test
  namespace: tenant-test
spec:
  databases: {}
  replicas: 2
  size: 10Gi
  storageClass: ""
  users: {}
status:
  conditions:
  - lastTransitionTime: "2024-12-10T09:53:32Z"
    message: Helm install succeeded for release tenant-test/postgres-test.v1 with chart postgres@0.7.1
    reason: InstallSucceeded
    status: "True"
    type: Ready
  - lastTransitionTime: "2024-12-10T09:53:32Z"
    message: Helm install succeeded for release tenant-test/postgres-test.v1 with chart postgres@0.7.1
    reason: InstallSucceeded
    status: "True"
    type: Released
  version: 0.7.1
```

你可以将该资源作为示例，通过 API 创建类似服务。只需将输出保存为文件，修改 `name` 及所需参数，然后使用 `kubectl` 创建新的 Postgres 实例：

```bash
kubectl apply -f postgres.yaml
```

## 使用 Terraform

Cozystack 与 Terraform 集成良好。你可以使用默认的 `kubernetes` provider 在 Cozystack API 中创建资源。

**示例：**

```hcl
provider "kubernetes" {
  config_path = "~/.kube/config"
}

resource "kubernetes_manifest" "vm_disk_iso" {
  manifest = {
    "apiVersion" = "apps.cozystack.io/v1alpha1"
    "appVersion" = "0.7.1"
    "kind"       = "Postgres"
    "metadata" = {
      "name"      = "test2"
      "namespace" = "tenant-test"
    }
    "spec" = {
      "replicas" = 2
      "size"     = "10Gi"
    }
  }
}
```

然后运行：

```bash
terraform plan
terraform apply
```

新的 Postgres 集群即会自动部署。

## 使用 Go 代码

Cozystack 将其自定义 Kubernetes 资源类型以 Go 模块形式发布，方便你在任何 Go 代码中管理 Cozystack 资源。详情与示例请参阅 [Go 类型](/docs/v1.7/cozystack-api/go-types/)页面。
