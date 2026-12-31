---
title: 调度类（Scheduling Classes）
linkTitle: 调度类
description: 使用 SchedulingClass 资源和 Cozystack 调度器将租户工作负载限定到特定节点或故障域。
weight: 150
source_digest: sha256:daf4769a22514cab3d34778d757f2e296b85c61fe4fa105aed089728b2fab87a
l10n: mt
translation_review: auto-reviewed
---

SchedulingClass 是一种集群作用域的自定义资源，允许管理员为租户工作负载定义调度放置策略。当为租户分配了调度类后，该租户的所有 Pod 都会自动路由至 Cozystack 自定义调度器，由该调度器将调度类定义的约束与 Pod 上已有的调度约束合并。

这使得平台运维人员无需修改各个应用 Chart，即可将租户固定到特定数据中心、可用区或节点组。

## 工作原理

该功能由两个组件协同实现：

1. **Lineage-controller Webhook**（属于 `cozystack` 的一部分）：一个变更准入 Webhook，用于拦截租户命名空间中的 Pod 创建请求。当命名空间带有 `scheduler.cozystack.io/scheduling-class` 标签时，Webhook 会为每个 Pod 设置 `schedulerName: cozystack-scheduler`，并添加 `scheduler.cozystack.io/scheduling-class` 注解。如果引用的 SchedulingClass CR 不存在（例如尚未安装调度器），Pod 将保持原样并按常规方式调度。

2. **Cozystack 调度器**（`cozystack-scheduler` 包）：一个与默认调度器并行运行的自定义 Kubernetes 调度器。在调度过程中，它解析 Pod 注解引用的 SchedulingClass，并将该 CR 中的约束（节点亲和性、Pod 亲和性/反亲和性、拓扑分布约束）与 Pod 自身的 spec 合并——整个合并过程完全在内存中完成，不会修改 API Server 中的 Pod 对象。

## 前置条件

- Cozystack v1.2+
- `cozystack-scheduler` 系统包（v0.2.0+）

## 安装调度器

```bash
cozypkg add cozystack.cozystack-scheduler
```

## 创建 SchedulingClass

SchedulingClass CR 沿用了熟悉的 Kubernetes 调度原语。所有字段均为可选——只需填写所需的约束即可。

### 示例：将工作负载固定到指定数据中心

```yaml
apiVersion: cozystack.io/v1alpha1
kind: SchedulingClass
metadata:
  name: dc-west
spec:
  nodeSelector:
    topology.kubernetes.io/region: us-west-2
```

分配到该调度类的 Pod 仅会被调度至带有 `topology.kubernetes.io/region=us-west-2` 标签的节点。

### 示例：跨可用区均匀分布

```yaml
apiVersion: cozystack.io/v1alpha1
kind: SchedulingClass
metadata:
  name: zone-spread
spec:
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: DoNotSchedule
```

{{% alert title="注意" %}}
当 `topologySpreadConstraint` 或 Pod 亲和性/反亲和性条目中的 `labelSelector` 为空（nil）时，调度器会自动填充匹配工作负载 Cozystack 应用标识标签（`apps.cozystack.io/application.group`、`.kind`、`.name`）的选择器。这意味着你可以定义通用的拓扑分布或反亲和性策略，而无需针对每个应用硬编码标签值。
{{% /alert %}}

### 示例：结合反亲和性要求使用专用节点

```yaml
apiVersion: cozystack.io/v1alpha1
kind: SchedulingClass
metadata:
  name: dedicated-nodes
spec:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
        - matchExpressions:
            - key: node-pool
              operator: In
              values:
                - dedicated
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      - topologyKey: kubernetes.io/hostname
```

该配置将工作负载固定到 `dedicated` 节点池中的节点，并将 Pod 分散到不同宿主机上。由于反亲和性的 `labelSelector` 会按应用自动填充，同一租户下不同应用的 Pod 仍可调度到同一节点上。

## SchedulingClass 完整规格参考

| 字段 | 类型 | 描述 |
|---|---|---|
| `spec.nodeSelector` | `map[string]string` | 所有目标节点都必须匹配的简单键值对节点标签。 |
| `spec.nodeAffinity` | [`NodeAffinity`](https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.31/#nodeaffinity-v1-core) | 强制与优先节点亲和性规则。 |
| `spec.podAffinity` | [`PodAffinity`](https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.31/#podaffinity-v1-core) | 强制与优先 Pod 同位部署规则。 |
| `spec.podAntiAffinity` | [`PodAntiAffinity`](https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.31/#podantiaffinity-v1-core) | 强制与优先 Pod 互斥部署规则。 |
| `spec.topologySpreadConstraints` | [`[]TopologySpreadConstraint`](https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.31/#topologyspreadconstraint-v1-core) | 用于在各故障域间均匀分布 Pod 的拓扑分布约束。 |

## 为租户分配 SchedulingClass

创建或编辑租户时，将 `schedulingClass` 参数设置为已有 SchedulingClass CR 的名称：

**通过 Dashboard：**

在租户创建表单的下拉列表中选择对应的调度类。

**通过 Helm values（`values.yaml`）：**

```yaml
schedulingClass: dc-west
```

**通过租户 Secret（子租户继承）：**

当上级租户分配了调度类时，所有子租户都会自动继承该调度类。子租户无法覆盖上级租户的调度类——只有在上级租户未设置调度类时，子租户才能自行设置。

分配操作会在租户的命名空间上写入 `scheduler.cozystack.io/scheduling-class` 标签。Webhook 会读取该标签（或从所属的 Application CR 解析），从而向 Pod 注入调度器名称与注解。

## 自动填充标签选择器

调度器（v0.2.0+）会自动填充 Pod 亲和性、Pod 反亲和性及拓扑分布约束条目中为空（nil）的 `labelSelector` 字段，所用的标签为 Pod 的 Cozystack 应用标识标签：

- `apps.cozystack.io/application.group`
- `apps.cozystack.io/application.kind`
- `apps.cozystack.io/application.name`

因此，如下通用的 SchedulingClass 配置：

```yaml
spec:
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      - topologyKey: kubernetes.io/hostname
```

会自动将反亲和性作用域限定为同一应用的 Pod——每个应用都会获得各自独立的反亲和性行为，无需为每个应用分别创建 SchedulingClass。

你可以在调度器的 Helm values 中覆盖默认标签键：

```yaml
defaultLabelSelectorKeys:
  - apps.cozystack.io/application.group
  - apps.cozystack.io/application.kind
  - apps.cozystack.io/application.name
```

如果某条目已显式配置 `labelSelector`，则会原样保留。

## 原生不支持 schedulerName 的 Operator

Cozystack 使用的部分 Operator 未在其 CRD 中暴露 `schedulerName` 字段。基于 Webhook 的机制在准入阶段直接变更 Pod，因此无论 Pod 由哪个 Operator 创建，均可透明生效：

- etcd-operator
- redis-operator（spotahome）
- mariadb-operator
- clickhouse-operator（altinity）

由这些 Operator 管理的工作负载无需任何额外配置。

## 验证配置

1. 确认调度器正在运行：

   ```bash
   kubectl get pods -n cozy-system -l app.kubernetes.io/name=cozystack-scheduler
   ```

2. 确认 SchedulingClass 已存在：

   ```bash
   kubectl get schedulingclasses
   ```

3. 检查租户命名空间是否已带有对应标签：

   ```bash
   kubectl get ns tenant-example -o jsonpath='{.metadata.labels.scheduler\.cozystack\.io/scheduling-class}'
   ```

4. 检查租户命名空间中的 Pod 是否正在使用自定义调度器：

   ```bash
   kubectl get pods -n tenant-example -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.schedulerName}{"\n"}{end}'
   ```
