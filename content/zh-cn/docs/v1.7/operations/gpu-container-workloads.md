---
title: 运行容器化 GPU 工作负载
linkTitle: GPU 容器
description: 在通过发行版包管理器安装了 NVIDIA 驱动和容器工具包的 Cozystack 管理节点上运行 CUDA Pod 及其他容器化 GPU 工作负载。
weight: 160
source_digest: sha256:be8552ed8143ff1825a034a47e7c82daa5f848e5934ecd0e02509e2c8b1d13ef
l10n: mt
translation_review: auto-reviewed
---

本文介绍如何在 Cozystack 管理集群节点上的常规 Kubernetes Pod 中运行 GPU 工作负载（CUDA、机器学习训练、推理）。本文面向典型的 Linux GPU 节点形态——即在 Ubuntu/Debian 上通过 `apt` 安装 NVIDIA 驱动与 `nvidia-container-toolkit`——并使用 `cozystack.gpu-operator` 包的 `container` 变体。具有同等驱动与工具包布局的其他发行版理论上同样适用，但未经定期测试。

如果你希望将整张 GPU 直通给 KubeVirt 虚拟机，请参见 [GPU 直通](/docs/v1.7/virtualization/gpu/)和[使用 HAMi 实现 GPU 共享](/docs/v1.7/kubernetes/gpu-sharing/)（HAMi 用于在租户 Kubernetes 集群中提供细粒度 GPU 共享；目前尚不支持将其直接叠加在管理集群的 `container` 变体之上——详见下文[细粒度 GPU 共享](#细粒度-gpu-共享)）。

{{< note >}}

`container` 变体已在上游通过 `helm template` 和单元测试验证，但尚未在物理 NVIDIA 硬件上完成端到端实测。请将下方的 CUDA Pod 流程视为试行方案，并在投入生产使用前先在自己的 GPU 节点上完成验证。

{{< /note >}}

## 何时选择该变体

`cozystack.gpu-operator` 包提供三种架构变体。当**全部**满足以下条件时，请选择 `container` 变体：

- 宿主机已通过发行版包管理器安装并运行 NVIDIA 驱动（在 Ubuntu/Debian 上为 `apt install nvidia-driver-*`；具有同等驱动包的其他发行版理论上同样适用，但未经定期测试）。Operator 不得加载自身的内核模块。
- 宿主机已安装 `nvidia-container-toolkit`（`apt install nvidia-container-toolkit`）并已注册到 containerd。Operator 不得部署自身的工具包 DaemonSet——否则会覆盖宿主机通过 `nvidia-ctk runtime configure` 写入的 `/etc/containerd/config.toml`，从而破坏宿主机运行时配置。
- 你希望将 GPU 以 `nvidia.com/gpu` 资源形式暴露给容器，而非直通给 KubeVirt 虚拟机。

另外两种变体适用于完全相反的宿主机形态：`default`（直通）会解绑宿主机驱动并绑定 `vfio-pci` 以实现虚拟机直通；`vgpu` 则需要专有的 NVIDIA vGPU 宿主机驱动及许可证服务器。在已经通过 apt 安装了驱动和容器工具包的宿主机上，这两种方案均无法正常工作——Operator 会与宿主机已有安装发生冲突。

## 前置条件

- 一个至少包含一台 GPU 节点的 Cozystack 管理集群。
- 该 GPU 节点运行 Ubuntu 或 Debian，并已通过发行版包管理器安装 NVIDIA 驱动（具有同等驱动与工具包布局的其他发行版理论上同样适用，但未经定期测试）。请通过 SSH 或 `kubectl debug node/<node-name>` 运行 `nvidia-smi` 进行验证——它必须能列出物理 GPU 并报告正常的驱动版本。
- 该 GPU 节点不得带有此前直通配置残留的 `nvidia.com/gpu.workload.config` 标签（可执行 `kubectl label node <node-name> nvidia.com/gpu.workload.config-` 将其移除）。`container` 变体依赖上游对无标签节点默认采用的 `container` 工作负载模式；残留的 `vm-passthrough` 标签会在单节点层面覆盖该默认行为，导致设备插件无法对外提供 GPU。从直通配置迁移节点时，请在下文 containerd 注册步骤之前（或同步）移除该标签。
- 同一节点已安装 `nvidia-container-toolkit` 并注册到 containerd。`apt install nvidia-container-toolkit` 仅安装二进制文件，不会自动配置 containerd，请显式注册运行时：

  ```bash
  sudo nvidia-ctk runtime configure --runtime=containerd
  sudo systemctl restart containerd
  grep nvidia /etc/containerd/config.toml   # must show the runtime entry
  ```

- 已配置指向管理集群的 `kubectl`。

在 `driver.enabled=false` 时，Operator 会在标准路径查找宿主机预装驱动，因此在标准 Ubuntu/Debian 安装上无需覆盖 `hostPaths.driverInstallDir`。Talos 会将驱动安装在非标准前缀路径下，因此 Operator 无法在默认路径找到它，需要不同的起始配置——可参考 [cozystack 仓库](https://github.com/cozystack/cozystack)中的 `packages/system/gpu-operator/examples/values-native-talos.yaml`，了解包含兼容 DaemonSet 与对应 `driverInstallDir` 覆盖配置的可行示例。

## 1. 安装 GPU Operator（container 变体）

当 `cozystack.gpu-operator` 位于 `bundles.enabledPackages` 且不在 `bundles.disabledPackages` 中时，平台的 `iaas` 组件包集合会部署 gpu-operator Package CR，并使用 `bundles.iaas.gpuOperatorVariant` 指定的变体。请在 Platform Package 的 values 中将其设为 `container`，并将 `cozystack.gpu-operator` 追加到现有的 `enabledPackages` 列表中（切勿覆盖原有列表）：

```yaml
bundles:
  iaas:
    enabled: true
    gpuOperatorVariant: container
  enabledPackages:
  - cozystack.gpu-operator
```

使用该变体时，组件包集合仍会以基础配置渲染 `KubeVirt` CR，但不会向其添加任何 GPU 关联配置（不启用 `HostDevices` 特性门控，也不生成 `permittedHostDevices` 表）。宿主机驱动保持绑定状态，因此节点上的 GPU 无法直通给虚拟机。

如果你需要覆盖组件包集合未暴露的选项（如驱动配置、自定义节点选择器、validator 或 dcgmExporter 调优），可改用手动编写名为 `cozystack.gpu-operator` 且 `variant: container` 的 `Package` CR，同时不要将 `cozystack.gpu-operator` 放入 `bundles.enabledPackages`，以免平台发布版本重复管理该 Package 并覆盖你的修改。将覆盖项放在 `spec.components.gpu-operator.values.gpu-operator` 下（该包封装了上游 Chart，因此上游设置位于嵌套的 `gpu-operator` 键下）。平台控制器无需组件包集合条目即可直接安装它：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.gpu-operator
spec:
  variant: container
  components:
    gpu-operator:
      values:
        gpu-operator: {}  # upstream gpu-operator chart overrides
```

```bash
kubectl apply -f gpu-operator-container.yaml
```

平台控制器会依据 `PackageSource`（`packages/core/platform/sources/gpu-operator.yaml`）解析该变体，从 OCI 仓库拉取 `values.yaml` 与 `values-container.yaml`，并将 Chart 安装至 `cozy-gpu-operator` 命名空间。

## 2. 验证 Operator 运行健康

`cozy-gpu-operator` 命名空间中的所有 Pod 均应进入 `Running` 状态：

```bash
kubectl get pods --namespace cozy-gpu-operator
```

示例输出（Pod 名称会有所不同）：

```console
NAME                                                          READY   STATUS    RESTARTS   AGE
gpu-feature-discovery-7jpzv                                   1/1     Running   0          2m
gpu-operator-7976b5b8fb-xqg2z                                 1/1     Running   0          3m
nvidia-cuda-validator-tjkfh                                   0/1     Completed 0          2m
nvidia-dcgm-exporter-rmpfg                                    1/1     Running   0          2m
nvidia-device-plugin-daemonset-cqj9w                          1/1     Running   0          2m
nvidia-operator-validator-q5n4k                               1/1     Running   0          3m
```

`container` 变体**不会**启动 `nvidia-driver-daemonset`、`nvidia-container-toolkit-daemonset` 或 `nvidia-vfio-manager`——这三者在设计上均固定关闭。

节点应当将 `nvidia.com/gpu` 宣告为可分配资源：

```bash
kubectl describe node <node-name>
```

```console
...
Capacity:
  ...
  nvidia.com/gpu:         2
  ...
Allocatable:
  ...
  nvidia.com/gpu:         2
...
```

## 3. 运行示例 CUDA Pod

创建一个申请 1 块 GPU 并执行 `nvidia-smi` 的 Pod：

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: cuda-smoke
spec:
  restartPolicy: OnFailure
  containers:
  - name: cuda
    image: nvcr.io/nvidia/cuda:12.4.1-base-ubuntu22.04
    command: ["nvidia-smi"]
    resources:
      limits:
        nvidia.com/gpu: 1
```

```bash
kubectl apply -f cuda-smoke.yaml
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/cuda-smoke --timeout=5m
kubectl logs cuda-smoke
```

输出应列出 Pod 可见的 GPU 设备，并显示宿主机运行的驱动版本。

## 细粒度 GPU 共享

`container` 变体通过上游 NVIDIA 设备插件暴露整张 GPU。如需细粒度共享（按 Pod 划分显存与算力配额），请参见[使用 HAMi 实现 GPU 共享](/docs/v1.7/kubernetes/gpu-sharing/)——目前该方案面向租户 Kubernetes 集群，在租户集群中启用 HAMi 会自动禁用 GPU Operator 内置的设备插件以避免资源注册冲突。目前尚不支持在管理集群上将 `cozystack.hami` 包直接叠加在 `container` 变体之上：本变体固定开启了 NVIDIA 设备插件，而 HAMi 自带独立的设备插件，两者同时运行会重复注册 `nvidia.com/gpu`。`cozystack.hami` 的 PackageSource 仅声明了 `dependsOn: cozystack.gpu-operator` 以控制安装顺序，并不会像租户 `kubernetes` 应用 Chart 那样自动禁用 Operator 的设备插件。

## 变体对比

| 工作负载形态 | 变体 | 宿主机驱动 | 宿主机容器工具包 | 说明 |
| --- | --- | --- | --- | --- |
| 容器（CUDA Pod、机器学习） | `container` | 必需 | 必需 | 本文档 |
| 整张 GPU 分配给单台虚拟机 | `default` | **不得**加载——由 Operator 绑定 `vfio-pci` | 不使用 | [GPU 直通](/docs/v1.7/virtualization/gpu/) |
| 将 GPU 切分给多台虚拟机 | `vgpu` | 专有 NVIDIA vGPU 宿主机驱动 | 不使用 | 需要 NVIDIA vGPU 许可证及 Delegated License Service 端点 |
