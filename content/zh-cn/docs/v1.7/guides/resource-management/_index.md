---
title: Cozystack 资源管理
linkTitle: 资源管理
description: 'CPU、内存和资源预设在 Cozystack 虚拟机、Kubernetes 集群与托管工作负载中的工作方式，以及如何通过 UI、CLI 或 API 重新配置资源。

  '
weight: 25
source_digest: sha256:8c98172dc85ca0da4e7fb49cabb82d290353f8c0c7cc72ea44d998de719a5716
l10n: mt
translation_review: auto-reviewed
---

## 简介

Cozystack 将包括系统组件和用户侧应用在内的所有组件都作为服务运行在同一个 Kubernetes 集群中，共享有限的 CPU 和内存资源池。

本指南介绍用户如何为应用配置可用资源，以及 Cozystack 如何处理这些配置。


## 服务资源配置

每个服务（托管应用、虚拟机或租户集群）的可用资源均在其配置文件中定义。
在 Cozystack 中有两种方式为服务指定可用 CPU 时间和内存：

-   使用资源预设（resource presets）。
-   显式指定资源配置。


### 使用资源预设

Cozystack 提供了若干命名资源预设。
每个用户侧服务（包括托管应用、租户 Kubernetes 集群和虚拟机）都带有默认的预设值。

部署服务时，通过 `resourcesPreset` 配置变量指定预设，例如：

```yaml
## @param resourcesPreset Default sizing preset used when `resources` is omitted.
resourcesPreset: "t1.small"
```

预设遵循云风格的 `<series>.<size>` 命名规范。五个系列覆盖完整的 CPU 与内存配比范围，每个系列提供八档规格（`nano` 至 `4xlarge`）：

| 系列 | CPU 与内存配比 | 典型使用场景 |
| ------ | ------------- | ------------------------------------------------- |
| `t1`   | `1:0.5`       | 微型 / 突发负载，低内存需求 |
| `c1`   | `1:1`         | 计算均衡型，CPU 密集型工作负载 |
| `s1`   | `1:2`         | 标准型——代理、缓存、轻量级服务 |
| `u1`   | `1:4`         | 通用型——数据库与消息队列 |
| `m1`   | `1:8`         | 内存密集型——搜索、分析、大型缓存 |

各档规格对应的 CPU：

| 规格       | CPU    |
| ---------- | ------ |
| `nano`     | `250m` |
| `micro`    | `500m` |
| `small`    | `1`    |
| `medium`   | `2`    |
| `large`    | `4`    |
| `xlarge`   | `8`    |
| `2xlarge`  | `16`   |
| `4xlarge`  | `32`   |

内存根据所属系列的配比推算。例如，`t1.small` 为 1 CPU / 512Mi，`c1.small` 为 1 CPU / 1Gi，`s1.small` 为 1 CPU / 2Gi，`u1.small` 为 1 CPU / 4Gi，`m1.small` 为 1 CPU / 8Gi。所有预设的临时存储均为 2Gi。

在 CPU 计量中，单位 `m` 表示单个完整 CPU 时间的千分之一。

#### 注意：旧版与实例类型格式的 `medium` 含义不同

旧版扁平预设 `medium` 对应 **1 CPU / 1Gi**，而新版实例类型中的 `*.medium` 规格对应 **2 CPU**。名称重合但资源量不同。下文旧版对照表保持准确——`medium → c1.small (1 CPU / 1Gi)`——但如果你先看了实例类型规格矩阵并选择 `c1.medium` 以“保持和以前一致”，你的 CPU 配额实际上会翻倍。拿不准时，请务必查阅下面的旧版到实例类型映射表。

#### 旧版扁平预设名称（已弃用）

在更名为实例类型格式之前存在的七个短名称目前仍作为向后兼容别名受支持。它们渲染出的 CPU 和内存与之前完全一致，因此现有的 HelmRelease 或应用 CR 行为不会改变。1:1 映射关系如下：

| 旧版名称  | CPU    | 内存    | 对应实例类型 |
| --------- | ------ | ------- | ------------------------ |
| `nano`    | `250m` | `128Mi` | `t1.nano`                |
| `micro`   | `500m` | `256Mi` | `t1.micro`               |
| `small`   | `1`    | `512Mi` | `t1.small`               |
| `medium`  | `1`    | `1Gi`   | `c1.small`               |
| `large`   | `2`    | `2Gi`   | `c1.medium`              |
| `xlarge`  | `4`    | `4Gi`   | `c1.large`               |
| `2xlarge` | `8`    | `8Gi`   | `c1.xlarge`              |

旧版名称计划在未来的 Cozystack 版本中移除；新编写的清单应使用实例类型格式。每当应用 CR 使用旧版值时，Cozystack API 服务器都会记录一条弃用警告，并提示建议替换的新值。

平台升级时会运行一次性迁移（Migration 39），遍历所有 `HelmRelease.spec.values` 以及 `apps.cozystack.io/v1alpha1` 下的所有应用 CR，将旧版值就地改写为对应的实例类型格式。该转换具备幂等性、尽力而为，且绝不会改变实际的 CPU 或内存配置。单个对象失败仅会记录警告，不影响其余对象的迁移完成。设置 `MIGRATION_DRY_RUN=1` 可在不实际修改的前提下预览将要应用的变更补丁。

Cozystack 预设定义在内部库 [`cozy-lib`](https://github.com/cozystack/cozystack/tree/main/packages/library/cozy-lib) 中。


### 显式定义资源

服务配置也可以通过 `resources` 变量显式定义可用 CPU 和内存。
Cozystack 为 `cpu` 和 `memory` 提供了简洁的配置格式：

```yaml
## @param resources Explicit CPU and memory configuration for each ClickHouse replica.
## When left empty, the preset defined in `resourcesPreset` is applied.
resources:
  cpu: 1
  memory: 2Gi
```

如果同时定义了 `resources` 和 `resourcesPreset`，系统将优先使用 `resources` 并忽略 `resourcesPreset`。


## 资源请求与限制

Cozystack 中的一切都作为 Kubernetes 服务运行，而 Kubernetes 在资源管理中使用两项核心机制：请求（requests）和限制（limits）。
先来明确两者的含义：

-   **资源请求（Resource request）**定义将为服务预留并始终保障提供的资源量。
    如果集群没有足够资源满足请求，服务将无法调度运行。

-   **资源限制（Resource limit）**定义服务最多可以从空闲资源池中使用的资源上限。

{{% alert color="info" %}}
关于 Kubernetes 中请求与限制工作机制的详细说明，请参阅 [Pod 和容器的资源管理](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/)。
{{% /alert %}}

CPU 时间易于在多个负载波动不均的服务之间共享。
因此，常见做法是设置较低的 CPU 请求值并配以更高的限制值。
对于 CPU 密集型服务，最佳比例通常为 1:2 或 1:4。
对于非 CPU 密集型服务，高达 1:10 的比例既能大幅提升资源利用率，又足以满足日常需求。

相反，内存一旦分配给服务，通常无法在不触发 OOM 终止服务的情况下回收。
因此，通常最好将内存请求设置为能够保障服务稳定运行的水平。


## CPU 超分比例（CPU Allocation Ratio）

Cozystack 提供了一个单一数据源配置变量 `cpuAllocationRatio`，用于统一定义所有服务的 CPU 请求与限制比例。

CPU 超分比例在 Platform Package 中配置：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full
  components:
    platform:
      values:
        # ...
        resources:
          cpuAllocationRatio: 4
```

默认情况下，`cpuAllocationRatio` 等于 10，即 CPU 请求为 CPU 限制的十分之一。
Cozystack 沿用了 [KubeVirt](https://kubevirt.io/user-guide/compute/resources_requests_and_limits/#cpu) 的这一默认值。

### Cozystack 如何推导 CPU 请求与限制

```yaml
## @param resources Explicit CPU and memory configuration for each ClickHouse replica.
## When left empty, the preset defined in `resourcesPreset` is applied.
resources:
  cpu: 1
  ## actual cpu limit: 1
  ## actual cpu request: (cpu / cpu-allocation-ratio)
  memory: 2Gi
```

### 示例 1，默认设置：`cpu-allocation-ratio: 10`

下表以 `t1` 系列为例展示预设 CPU（旧版 `nano … 2xlarge` 别名使用相同的 CPU 值；其他系列同档规格也共享相同的 `cpu` 列，因此 `c1.small`、`s1.small`、`u1.small` 和 `m1.small` 同样都是 `cpu: 1`）。

| 预设名称 | `resources.cpu` | 实际 CPU 请求 | 实际 CPU 限制 |
|-------------|-----------------|--------------------|------------------|
| `t1.nano`   | `250m`          | `25m`              | `250m`           |
| `t1.micro`  | `500m`          | `50m`              | `500m`           |
| `t1.small`  | `1`             | `100m`             | `1`              |
| `t1.medium` | `2`             | `200m`             | `2`              |
| `t1.large`  | `4`             | `400m`             | `4`              |
| `t1.xlarge` | `8`             | `800m`             | `8`              |
| `t1.2xlarge`| `16`            | `1600m`            | `16`             |
| `t1.4xlarge`| `32`            | `3200m`            | `32`             |

### 示例 2：`cpu-allocation-ratio: 4`

| 预设名称 | `resources.cpu` | 实际 CPU 请求 | 实际 CPU 限制 |
|-------------|-----------------|--------------------|------------------|
| `t1.nano`   | `250m`          | `62m`              | `250m`           |
| `t1.micro`  | `500m`          | `125m`             | `500m`           |
| `t1.small`  | `1`             | `250m`             | `1`              |
| `t1.medium` | `2`             | `500m`             | `2`              |
| `t1.large`  | `4`             | `1`                | `4`              |
| `t1.xlarge` | `8`             | `2`                | `8`              |
| `t1.2xlarge`| `16`            | `4`                | `16`             |
| `t1.4xlarge`| `32`            | `8`                | `32`             |

## v0.31.0 之前的配置格式

在 Cozystack v0.31.0 之前，服务配置允许用户显式指定 requests 和 limits。
从早期版本升级到 Cozystack v0.31.0 或更高版本后，这些已有服务无需立即修改即可继续运行。

但当用户后续更新这些应用时，需要将配置改为新格式。

```yaml
resources:
  requests:
    cpu: 250m
    memory: 512Mi
  limits:
    cpu: 1
    memory: 2Gi
```

引入这一变更的原因主要有几点：

托管应用假设用户无需深入掌握 Kubernetes 底层细节。
而显式配置 requests/limits 属于一种“泄漏抽象（leaky abstraction）”，容易令用户困惑并引发错误配置。

对于基于 Cozystack 运营公有云的托管服务商而言，全云统一超分比例至关重要。
这一机制有助于保障稳定的服务质量并简化计费模型。

在租户 Kubernetes 集群中部署自有应用的用户，依然可以自由定义精确的资源请求和限制。
