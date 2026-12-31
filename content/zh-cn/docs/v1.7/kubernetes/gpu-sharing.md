---
title: 使用 HAMi 实现 GPU 共享
linkTitle: GPU 共享
description: 在租户 Kubernetes 集群中使用 HAMi 启用细粒度 GPU 共享。
weight: 50
source_digest: sha256:eb5c56df70af49fd920342b052b22250a86e3a710e6c5383875698d0970e6ffd
l10n: mt
translation_review: auto-reviewed
---

[HAMi](https://github.com/Project-HAMi/HAMi)（Heterogeneous AI Computing Virtualization Middleware，异构 AI 计算虚拟化中间件）是一个 CNCF Sandbox 项目，用于在 Kubernetes 中实现细粒度 GPU 共享。无需将整块 GPU 独占分配给单个工作负载，HAMi 允许容器按需请求特定大小的 GPU 显存和计算核心。

{{% alert color="info" %}}
本指南适用于**租户 Kubernetes 集群中的容器** GPU 共享。如需将 GPU 直通给管理集群上的虚拟机，请参见 [GPU 直通](/docs/v1.7/virtualization/gpu/)。
{{% /alert %}}

## 工作原理

HAMi 位于 Kubernetes 调度器与 NVIDIA GPU 驱动之间：

- **Scheduler Extender** 提供 GPU 感知的调度决策（过滤和绑定），确保 Pod 调度到具备足够 GPU 容量的节点上。
- **Device Plugin** 向 kubelet 注册虚拟 GPU 资源（`nvidia.com/gpu`、`nvidia.com/gpumem`、`nvidia.com/gpucores`）。
- **MutatingWebhook** 自动将 GPU Pod 路由至 HAMi 调度器。
- **HAMi-core**（`libvgpu.so`）通过 `LD_PRELOAD` 注入工作负载容器，在 CUDA API 层面强制执行显存和算力隔离。

启用 HAMi 后，GPU Operator 内置的设备插件会自动禁用，以避免资源注册冲突。

## 前置条件

- 一个包含启用了 GPU 的工作节点（配置了 GPU 的节点组）的租户 Kubernetes 集群。
- 租户集群上已启用 GPU Operator 插件。

## 启用 HAMi

在租户 Kubernetes 集群配置中同时启用 GPU Operator 和 HAMi：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: my-cluster
  namespace: tenant-example
spec:
  nodeGroups:
    gpu-workers:
      minReplicas: 1
      maxReplicas: 3
      instanceType: u1.xlarge
      gpus:
        - name: nvidia.com/GA102GL_A10
  addons:
    gpuOperator:
      enabled: true
    hami:
      enabled: true
```

应用该配置：

```bash
kubectl apply -f my-cluster.yaml
```

## 请求细粒度 GPU 资源

HAMi 运行后，工作负载即可请求细粒度 GPU 资源：

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: gpu-workload
spec:
  containers:
    - name: cuda-app
      image: nvcr.io/nvidia/cuda:11.8.0-base-ubuntu20.04
      resources:
        limits:
          nvidia.com/gpu: 1
          nvidia.com/gpumem: 3000
          nvidia.com/gpucores: 30
```

上述示例使用绝对显存值（`gpumem`）。如需在不同显存大小的 GPU 型号之间保持可移植性，请使用 `gpumem-percentage`。

| 资源 | 说明 |
| --- | --- |
| `nvidia.com/gpu` | 请求的虚拟 GPU 数量 |
| `nvidia.com/gpumem` | GPU 显存上限（单位：MiB） |
| `nvidia.com/gpucores` | GPU 计算核心百分比（1–100） |
| `nvidia.com/gpumem-percentage` | 按百分比指定的 GPU 显存上限（1–100） |

如果你希望在不依赖具体显存大小的情况下，使限制在不同型号的 GPU 之间保持可移植，请使用 `nvidia.com/gpumem-percentage` 替代 `nvidia.com/gpumem`。

如果省略 `gpumem` 和 `gpucores`，容器将获得整块 GPU 的显存和计算能力。请注意，此时 HAMi 的虚拟化层仍处于激活状态——这与裸金属 GPU 直通不同。

## 自定义配置

可以通过插件配置中的 `valuesOverride` 调整 HAMi 的行为：

```yaml
addons:
  hami:
    enabled: true
    valuesOverride:
      hami:
        devicePlugin:
          deviceSplitCount: 10
          deviceMemoryScaling: 1
        scheduler:
          defaultSchedulerPolicy:
            nodeSchedulerPolicy: binpack
            gpuSchedulerPolicy: spread
```

以下所有参数均相对于上述示例中的 `valuesOverride.hami` 键。

| 参数 | 说明 | 默认值 |
| --- | --- | --- |
| `devicePlugin.deviceSplitCount` | 每块物理 GPU 最多可切分的虚拟 GPU 数量 | `10` |
| `devicePlugin.deviceMemoryScaling` | 显存超分系数（>1.0 启用超分） | `1` |
| `scheduler.defaultSchedulerPolicy.nodeSchedulerPolicy` | 节点调度策略：`binpack` 或 `spread` | `binpack` |
| `scheduler.defaultSchedulerPolicy.gpuSchedulerPolicy` | GPU 调度策略：`binpack` 或 `spread` | `spread` |

## 已知限制

### glibc 兼容性

HAMi-core 依赖一个在 glibc 2.34 中已移除的私有 glibc 符号（`_dl_sym`）。这**仅影响工作负载容器镜像**——HAMi 自身组件及宿主机操作系统不受影响。

| 基础镜像 | glibc | 隔离能力 |
| --- | --- | --- |
| Ubuntu 20.04 | 2.31 | 完整（显存 + 算力） |
| Ubuntu 22.04 | 2.35 | 仅显存隔离（算力隔离会静默失效） |
| Ubuntu 24.04 | 2.39 | 无隔离（HAMi-core 静默加载失败） |
| Alpine（musl） | 不适用 | 不兼容 |

{{% alert color="warning" %}}
当 HAMi-core 加载失败时，工作负载仍会运行，但没有任何 GPU 资源限制。这可能导致同节点部署的其他工作负载发生 GPU 显存溢出（OOM）错误。
{{% /alert %}}

Ubuntu 22.04 与 24.04 的行为差异基于上游测试结果——详情请参见 [HAMi-core #174](https://github.com/Project-HAMi/HAMi-core/issues/174)。

当前大多数 CUDA 12.x 和 PyTorch 2.x 镜像都基于 Ubuntu 22.04 及以上版本，因此算力隔离无法生效。在[上游修复](https://github.com/Project-HAMi/HAMi-core/issues/174)合并之前，如需完整隔离，请使用基于 Ubuntu 20.04 或更早版本的镜像。

### Alpine / musl libc

HAMi-core 与 musl libc 不兼容，仅支持基于 glibc 的容器镜像（Debian、Ubuntu、RHEL）。
