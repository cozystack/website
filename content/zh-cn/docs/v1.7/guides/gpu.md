---
title: Cozystack 中的 GPU
linkTitle: GPU
description: Cozystack 如何向 Pod、虚拟机和租户 Kubernetes 集群提供 GPU：路径选择、前置条件与能力边界。
weight: 35
source_digest: sha256:3ce201342249041a9d762747c48dc0e610b2b16bb9c1c5049d0a835b3ee95f9b
l10n: mt
translation_review: auto-reviewed
---

Cozystack 可以将 GPU 提供给容器、虚拟机或租户 Kubernetes 集群内部的工作负载。这几种方式各自对应独立路径和指南，且不能随意互换：每个管理集群只需做一次选择，即决定宿主机上由谁接管显卡，而这一决定会锁定该集群中所有 GPU 节点能够提供的服务类型。本页是整体路线图，帮助你判断哪种路径合适、需要付出什么代价以及排除了哪些能力。

## 选择路径

| GPU 消费方 | 运行位置 | 共享粒度 | 启用方式 | 指南 |
| --- | --- | --- | --- | --- |
| 容器：CUDA Pod、训练、推理 | 管理集群 | 整卡 | `bundles.iaas.gpuOperatorVariant: container`，并在 `bundles.enabledPackages` 中加入 `cozystack.gpu-operator` | [容器化 GPU 工作负载](/docs/v1.7/operations/gpu-container-workloads/) |
| 单个虚拟机 | 管理集群 | 整卡 | `bundles.iaas.gpuOperatorVariant: default`（默认），并在 `bundles.enabledPackages` 中加入 `cozystack.gpu-operator` | [GPU 直通](/docs/v1.7/virtualization/gpu/) |
| 多个虚拟机共享单张显卡 | 管理集群 | vGPU 规格（profile） | `bundles.iaas.gpuOperatorVariant: vgpu`，并在 `bundles.enabledPackages` 中加入 `cozystack.gpu-operator` | [NVIDIA vGPU](/docs/v1.7/virtualization/vgpu/) |
| 租户 Kubernetes 集群内的容器 | Tenant 集群 | 整卡 | 在租户集群启用 `addons.gpuOperator.enabled`，并在其工作节点池声明 GPU | [托管 Kubernetes](/docs/v1.7/kubernetes/) |
| 租户 Kubernetes 集群内的容器，单卡多 Pod 共享 | Tenant 集群 | 按 Pod 划分显存与算力配额 | 上述配置，外加 `addons.hami.enabled` | [使用 HAMi 共享 GPU](/docs/v1.7/kubernetes/gpu-sharing/) |

本页所有内容均针对 NVIDIA 显卡。`cozystack.gpu-operator` 包封装了 NVIDIA GPU Operator，而平台自带的 KubeVirt 宿主机设备默认配置覆盖 PCI 厂商 ID `10DE`。

## 每个管理集群只能选择一种变体

`cozystack.gpu-operator` 包提供三种变体，它们的区别在于宿主机上由谁持有 GPU。

- **`default`**：Operator 将 `vfio-pci` 绑定到显卡，使 GPU 可以直通给虚拟机。宿主机本身不得安装 NVIDIA 驱动。
- **`vgpu`**：由专有的 NVIDIA vGPU 宿主机驱动接管并对显卡进行切分，每个切片作为一块 GPU 分配给一台虚拟机。
- **`container`**：宿主机通过发行版自带安装的驱动持有显卡，Operator 仅负责将其上报给 kubelet。Operator 的驱动、容器工具包和 VFIO 组件均被固定关闭，以免与宿主机已有安装发生冲突。

变体是作用于整个管理集群的单一配置。整个集群只运行一个 `cozystack.gpu-operator` Package 及其选定变体，所有变体都会将同一个 `gpu-operator` release 安装到 `cozy-gpu-operator` 中，从而同时覆盖所有 GPU 节点。单个集群不能同时混跑容器 GPU 节点和直通节点：切换到 `container` 会关闭全部节点上的 VFIO 管理。

切换变体的代价很高，因为每种变体对宿主机上的显卡持有者都有不同预期。直通变体一旦检测到宿主机预装了驱动就会拒绝绑定 `vfio-pci`，而容器变体在驱动解绑后则无设备可上报。因此，请在部署任何工作负载前确定好变体，并将集群变体切换视为所有 GPU 宿主机的整体迁移，而非简单的配置值修改。如果某个节点已经出现宿主机驱动与直通变体同时争抢显卡的情况，请参阅 [GPU Operator：宿主机驱动](/docs/v1.7/operations/troubleshooting/gpu-operator-host-driver/)了解故障现象与恢复方法。

对于面向虚拟机的两种变体，平台会自动在 KubeVirt 自定义资源上开启 `HostDevices` 特性门控，并接管其 `permittedHostDevices` 列表。你无需执行 `kubectl edit kubevirt`，且直接手工编辑线上资源并不可持久：下次平台升级 kubevirt release（例如版本升级）时手工改动会被覆盖。默认包含哪些设备取决于所选变体；[GPU 直通](/docs/v1.7/virtualization/gpu/)展示了如何通过平台配置值添加新显卡型号。`container` 变体不启用上述任何机制：宿主机驱动保持绑定，虚拟机无法获得任何 GPU。

## Tenant 集群构建在直通之上

租户 Kubernetes 集群运行各自独立的 GPU Operator，以集群插件形式启用，配置与管理集群相互独立。但由于其工作节点本质上是虚拟机，GPU 必须先作为 KubeVirt 宿主机设备传递进去。因此，管理集群必须先运行面向虚拟机的变体，租户节点才能看到 GPU；租户节点池则请求管理集群上报的资源名称，例如 `nvidia.com/GA102GL_A10`。请务必通过 `kubectl describe node <node> | grep nvidia.com/` 获取准确字符串，而不要凭显卡型号猜测——该名称衍生自 PCI IDs 数据库，会完整保留该条目中的每个标记。

进入租户集群后，GPU 默认以整卡形式提供给 Pod，也可以配合 [HAMi](/docs/v1.7/kubernetes/gpu-sharing/) 按显存和算力配额切分。关于租户在 AI 工作负载方面支持的能力（Dynamic Resource Allocation、Kueue、DCGM 指标），请参阅 [AI 一致性](/compliance/ai-conformance/)页面及每项对应的检查命令。

## 各路径未覆盖的边界

**MIG 实例无法分配给虚拟机。**MIG 在单个 PCIe 设备内部将显卡划分为隔离实例，而 VFIO 只能直通整个 PCIe 设备。虚拟机只能获得整张显卡，或通过 vGPU 获得带许可的切片。

**vGPU 需要 NVIDIA 许可证。**它要求拥有 NVIDIA vGPU Software 或 AI Enterprise 订阅，并配备可访问的 NVIDIA License System 实例——云托管（CLS）或自托管（DLS）均可。该驱动不可再分发，这也是不推荐在 Talos Linux 上运行 vGPU 的原因：在 NVIDIA 现行条款下，Sidero 无法将其打包进系统扩展。

**HAMi 不能叠加在管理集群的 `container` 变体之上。**该变体会保持 NVIDIA 设备插件开启，而 HAMi 自带设备插件，两者同时运行都会注册 `nvidia.com/gpu`。目前细粒度切分共享仅作为租户集群能力提供，在租户集群中，租户 chart 会自动为你关闭 Operator 自带的设备插件。

## 各主题页面索引

- [容器化 GPU 工作负载](/docs/v1.7/operations/gpu-container-workloads/)：管理集群节点上的 CUDA Pod，以及 `container` 变体依赖的宿主机前置条件。
- [GPU 直通](/docs/v1.7/virtualization/gpu/)：将整张 GPU 分配给虚拟机、KubeVirt 配置，以及添加默认列表之外的显卡型号。
- [NVIDIA vGPU](/docs/v1.7/virtualization/vgpu/)：将单张显卡切分给多台虚拟机、规格分配与许可证配置。
- [使用 HAMi 共享 GPU](/docs/v1.7/kubernetes/gpu-sharing/)：租户集群内 Pod 的细粒度 GPU 共享、资源名称以及隔离限制。
- [GPU Operator：宿主机驱动](/docs/v1.7/operations/troubleshooting/gpu-operator-host-driver/)：恢复宿主机驱动与直通变体同时争抢显卡的节点。
- [AI 一致性](/compliance/ai-conformance/)：租户集群满足的 AI 一致性要求以及各项检查命令。
