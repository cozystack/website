---
title: 创建后 storageClass 不可变
linkTitle: storageClass 不可变性
description: 为何 storageClass 在创建后不可更改、Chart schema 在何处强制执行该约束以及覆盖哪些应用。
weight: 170
source_digest: sha256:ec127ef0b665112320b0cffd6759c816a70093f442ca426a0a387ef1800a7403
l10n: mt
translation_review: auto-reviewed
---

所有暴露 `storageClass` 参数的有状态 Cozystack 应用都在 Chart schema 中将其声明为不可变（`x-kubernetes-validations: [{rule: "self == oldSelf"}]`）。本文档说明该契约及其强制执行机制。

## 原因

`storageClass` 绑定到 StatefulSet 的 PVC 模板。Kubernetes 在创建 PVC 时即固定了 `PersistentVolumeClaim.spec.storageClassName`——在已有 StatefulSet 上编辑 `volumeClaimTemplates[].spec.storageClassName` 并不会追溯迁移任何数据。在已有资源上修改 `storageClass` 的用户可能会误以为数据正在迁移到新的存储类，而实际上并不会。在 schema 层锁定该字段可使这一契约清晰明确。

## 强制执行方

| 消费方 | 行为 |
| --- | --- |
| Cozystack UI（`packages/system/dashboard/images/console`） | 从 Chart 的 `openAPISchema` 读取 CEL 规则，并在编辑表单中将 `storageClass` 渲染为禁用且附带提示说明的字段。保存时的覆盖层会在 PUT 前恢复原值。 |
| 针对 Cozystack 聚合 apiserver 的 `kubectl edit` / `kubectl patch` | **当前仍被接受**——聚合 apiserver 尚未对嵌入在 `ApplicationDefinition.openAPISchema` 中的 CEL 规则求值。修改会通过，但不会传播到已有 PVC（参见上文“原因”），因此不会造成数据损坏。apiserver 侧的强制校验在 cozystack/cozystack#2657 中跟进。 |
| 针对原生 CRD 的 `kubectl edit` / `kubectl patch` | 当前已由标准 apiextensions apiserver 强制执行。 |

## 覆盖的应用

以下 Chart 至少将一处 `storageClass` 字段标注为不可变：

- `clickhouse`、`foundationdb`、`harbor`、`kafka`（Kafka broker + KRaft controller）、`kubernetes`、`kubernetes-nodes`、`mariadb`、`mongodb`、`nats`、`openbao`、`opensearch`、`postgres`、`qdrant`、`rabbitmq`、`redis`、`valkey`、`vm-disk`。

`kubernetes-nodes` Chart 将其按池配置的 `storageClass`（工作节点系统盘存储类，默认为 `replicated`）和 `cluster` 字段均标注为不可变。`storageClass` 与上表中的其他 Chart 遵循相同的 PVC 模板契约，因此出于上文“原因”所述理由适用简单的 `self == oldSelf` 规则。`cluster` 不可变则是出于另一原因：它将节点池的 CAPI 对象关联到唯一的父集群 `kubernetes-<cluster>`，将运行中的节点池重新指向另一个集群会让正在运行的工作节点虚拟机沦为孤儿资源，而非迁移它们。

## `vm-disk` 同样冻结 `source`

除 `storageClass` 外，`vm-disk` Chart 还将 `source` 标注为不可变，其机制不同于上述 PVC 模板的原因。`vm-disk` 渲染单个 `DataVolume`，而 `DataVolume.spec` 在 CDI 中本身就是不可变的：一旦 DataVolume 创建完成，编辑 `spec.source`（或 `spec.storage.storageClassName`）不会产生任何效果。因此 Chart 会查找已有 DataVolume 并复用其已存储的 `spec`；如果没有额外校验，对 `.Values.source` 的修改就会变成静默无操作，而 HelmRelease 仍报告成功——导致 CR 与集群实际状态产生偏差且没有任何诊断提示（cozystack/cozystack#2985）。

由于聚合 apiserver 尚未对 CEL 规则求值（参见上表及 cozystack/cozystack#2657），`vm-disk` 增加了第二道 Chart 级防护，也是当前实际生效的强制校验：当请求的 `storageClass` 或 `source` 与磁盘创建时的值不同时，`templates/dv.yaml` 会使渲染失败。两项检查均与创建时记录在注解中的运维输入值比对——即 `vm-disk.cozystack.io/storage-class` 和 `vm-disk.cozystack.io/source`——它们仅在创建时写入并原样保留，绝不会被未生效的编辑覆盖。即使使用集群默认存储类（`""`）也会写入 `storage-class` 注解，并且以键的存在与否（而非值是否非空）标识已记录的存储类，因此以 `""` 创建的磁盘若日后改为具体存储类同样会被拦截。记录输入而非读取线上对象在两个维度上都很重要：镜像克隆的 PVC 名称带有 Chart 版本前缀（`vm-image-` 曾重命名为 `vm-default-images-`），会随升级自动漂移而并非运维编辑；而被纳管或外部创建的 DataVolume 的线上 PVC `storageClassName` 也可能合法地与 CR 默认值不同，并非发生了修改。

对于在这些注解引入前创建（或带外创建）的磁盘，处理逻辑采取保守策略，确保正常运行的 Release 永不死锁。对于 `source`，此类磁盘会直接与其存储的 `spec.source` 比对，但仅限于该存储源属于 Chart 自身可生成的结构（`blank`、仅含 `url` 的 `http`、`upload`，或仅含 `name`/`namespace` 的 `pvc`）。使用 `spec.sourceRef` 的被纳管 DataVolume，或 Chart 无法渲染的源类型（`registry`、`snapshot`、`imageio`、带 `secretRef` 的 `http`、跨命名空间的 `pvc`）没有可比来源，会直接放行而不会因不匹配报错。镜像克隆豁免仅在已存储源为 `cozy-public` `pvc` **且**当前请求同样是镜像时触发——这是唯一无法区分 `vm-image-` → `vm-default-images-` 前缀漂移与真实镜像名变更的场景；若从镜像源改为其他类型仍会被拦截。对于 `storageClass`，不存在安全的线上回退比对方式（CR 默认值未必反映被纳管磁盘的真实存储类），因此未带注解的磁盘在此不做拦截，最终将由 apiserver CEL（cozystack/cozystack#2657）覆盖。要真正修改 `storageClass` 或 `source`，请删除并重建磁盘；容量扩容是唯一可变的维度，由 `templates/pvc-resize-hook.yaml` 单独处理。

`storageClass` 注解记录的是创建时实际生效的值，包括来自 Chart `values.yaml` 默认值（`replicated`）而非运维显式填写的值。通过聚合 apiserver 创建的应用会将默认值固化写入 CR，因此保持稳定；但直接消费 HelmRelease 且省略 `storageClass` 的用法记录的是当时的 Chart 默认值，若未来 Chart 版本更改该默认值，所有此类未改动过的 Release 都会开始渲染失败，直到其 CR 显式固定旧值或重建磁盘。基于与上述 `source` 序列化相同的原因，请将 `storageClass` 默认值视为不可变契约。

`source` 注解是 `.Values.source` 经 `toJson` 得到的逐字节结果，因此与 source schema 的精确序列化格式耦合。新增带有 schema 默认值的子字段（apiserver 会将其固化写入所有 CR）会导致未改动过的磁盘上记录的 JSON 与请求的 JSON 产生偏差；此类变更需要配套注解迁移方案，而不能仅做裸 schema 升级。

如果你新增了暴露 `storageClass` 的有状态 Chart，请以相同方式进行标注：

```yaml
## @param {string} storageClass - StorageClass used to store the data.
## @immutable
storageClass: ""
```

对于声明在 `@typedef` 内部的字段，请将 `## @immutable` 放在需要附加该约束的 `## @field` 的下一行。
