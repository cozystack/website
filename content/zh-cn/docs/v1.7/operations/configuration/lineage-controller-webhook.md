---
title: Lineage Controller Webhook
linkTitle: Lineage Controller Webhook
description: 介绍 lineage-controller-webhook 的作用、部署形态以及唯一值得关注的配置项。
weight: 40
source_digest: sha256:05179604c2c39cd2f5e6a6a0d6c4a5f2f0567961781ce98eef7fc335dd0bfe99
l10n: mt
translation_review: auto-reviewed
---

**lineage controller webhook** 是随 `cozystack.cozystack-engine` Package 一同提供的变更准入 Webhook（mutating admission webhook）。每当租户的 `Pod`、`Secret`、`Service`、`PersistentVolumeClaim`、`Ingress` 或 `WorkloadMonitor` 发生 CREATE 或 UPDATE 时，它会沿属主关系图向上追溯，并将所属 Cozystack `Application` 的身份信息以标签形式写入该资源（`apps.cozystack.io/application.{group,kind,name}`）。Cozystack 控制台、聚合 API 服务器以及 SchedulingClass 机制均依赖这些标签。

该 Webhook 以 `failurePolicy: Fail` 注册，因此 kube-apiserver 必须能够访问健康的 Webhook Pod，租户资源的 CREATE/UPDATE 请求才能成功。

## 默认部署形态

该 Chart 参考 `cozystack-api` 的部署形态部署单个 `Deployment`：

- **2 个副本**（可通过 `replicas` 覆盖）。
- **软 `nodeAffinity`**，优先调度至带有 `node-role.kubernetes.io/control-plane` 标签的节点（`Exists` 同时匹配 Talos 的空值和 k3s/kubeadm 的 `"true"`）。该偏好为**软性**——当存在可达的控制平面节点时 Pod 会落在该节点上，否则调度至任意工作节点。对于托管 Kubernetes（EKS / AKS / GKE）、Cozy-in-Cozy 租户集群或任何控制平面节点不可见的集群，无需进行任何覆盖，Webhook 会自动调度到其他节点。
- **宽松 `tolerations`**（`{operator: Exists}`），确保在软亲和性满足时，带有 `NoSchedule` 污点的控制平面节点能够接纳该 Pod。
- **基于 `kubernetes.io/hostname` 的软 `podAntiAffinity`**，尽力将副本分散部署到不同节点。
- **`PodDisruptionBudget`**，设置为 `maxUnavailable: 1`。在 `replicas: 2+` 时将中断限制为最多一个 Pod；在 `replicas: 1` 时相当于无额外阻塞的空操作。
- **Service 的 `spec.trafficDistribution: PreferClose`**，使 apiserver 在本节点存在 Webhook 端点时优先走本地端点，否则透明回退至远程端点。需要 Kubernetes ≥ 1.31；旧版本集群会静默回退到默认的集群级分发（仍然安全，仅无本地亲和性偏好）。

这种部署形态可直接适用于 Cozystack 支持的所有 Kubernetes 发行版。正常运维中无需覆盖任何配置。

## 增加副本数

如果你需要超过两个副本（例如在五节点控制平面上为每个 apiserver 同节点部署一个 Webhook Pod），可以像覆盖其他组件一样通过 `cozystack.cozystack-engine` Package 覆盖 `replicas` 值（参见[组件](/docs/v1.7/operations/configuration/components/)）：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-engine
  namespace: cozy-system
spec:
  variant: default
  components:
    lineage-controller-webhook:
      values:
        lineageControllerWebhook:
          replicas: 5
```

## `localK8sAPIEndpoint.enabled` 已弃用

该 Chart 仍暴露了 `localK8sAPIEndpoint.enabled`：设为 `true` 时会注入 `KUBERNETES_SERVICE_HOST=status.hostIP` 和 `KUBERNETES_SERVICE_PORT=6443`，让 Webhook 直接访问本节点上的 apiserver。该选项最初是为了降低 Webhook 到 apiserver 路径的延迟而添加的。目前它已默认设为 `false`，待 Webhook 自身解决延迟问题后将被移除。

{{% alert title="重要" color="warning" %}}
请勿在默认 Chart 配置下启用 `localK8sAPIEndpoint.enabled`。注入的 `status.hostIP` 仅在 Pod 运行于托管 kube-apiserver 的节点上时才有效，而 Chart 的软控制平面亲和性并不保证这一点。启用该标志后，一旦 Pod 被调度到非控制平面节点，控制器会因连接非 apiserver IP 而陷入崩溃循环——结合 `failurePolicy: Fail`，这将导致租户 CREATE/UPDATE 全面中断。
{{% /alert %}}

## 验证部署

```bash
kubectl -n cozy-system get deploy lineage-controller-webhook
kubectl -n cozy-system get pods -l app=lineage-controller-webhook
kubectl -n cozy-system get svc lineage-controller-webhook -o yaml | grep trafficDistribution
```

通过 apiserver 触发一次快速的端到端校验：

```bash
kubectl create ns lineage-webhook-test
kubectl -n lineage-webhook-test create service clusterip probe \
  --clusterip=None --dry-run=server
kubectl delete ns lineage-webhook-test
```

服务端 dry-run CREATE 会经过该变更准入 Webhook；如果 Webhook 不可达，命令会报错 `failed calling webhook "lineage.cozystack.io"`。
