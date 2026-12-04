---
title: 面向虚拟机的 NVIDIA vGPU
linkTitle: vGPU
description: 通过 GPU Operator 软件包的 vgpu 变体将单块物理 NVIDIA GPU 切分并共享给多台虚拟机，包含 SR-IOV 配置文件分配和 DLS 许可。
weight: 45
source_digest: sha256:fe057a1d7279a444ac1d33d6cf916a66942ef8f8e9af1dc6bb692f22a5fed773
l10n: mt
translation_review: auto-reviewed
---

本文介绍如何配置支持 NVIDIA vGPU 的 GPU Operator 软件包，从而将单块物理 GPU 切分并共享给多台虚拟机。如需将整块 GPU 分配给单台虚拟机，请参阅 [GPU 直通](/docs/v1.7/virtualization/gpu/)；如需在容器而非虚拟机中使用 GPU，请参阅 [容器化 GPU 工作负载](/docs/v1.7/operations/gpu-container-workloads/)。

已于 2026-04-29 在 KubeVirt `main`（`virt-handler` 每日构建版 `20260429_74d7c52588`）、`cozystack.gpu-operator` 的 `vgpu` 变体、NVIDIA vGPU 20.0 宿主机驱动 `595.58.02` 以及 GRID 客户机驱动 `595.58.03` 上验证通过。

## 两种驱动模型

根据 GPU 架构代际的不同，NVIDIA 的 vGPU 驱动在宿主机侧使用两种不同的模型：

- **中介设备（mdev）**——适用于 Pascal / Volta / Turing / Ampere（直至 A100 和 A30）。驱动在 `/sys/class/mdev_bus/` 下创建 `mdev` 父设备；KubeVirt 通过 `permittedHostDevices.mediatedDevices` 对外通告这些设备。
- **基于单 VF sysfs 的 SR-IOV**——适用于 vGPU 17/20 驱动分支上的 Ada Lovelace（L4、L40、L40S 等）和 Blackwell（B100 等）。驱动创建 SR-IOV 虚拟功能（VF）；配置文件通过 `/sys/bus/pci/devices/<VF>/nvidia/current_vgpu_type` 进行选择。自 [kubevirt/kubevirt#16890](https://github.com/kubevirt/kubevirt/pull/16890) 合并起，KubeVirt 通过 `permittedHostDevices.pciHostDevices` 通告 VF。

本指南重点介绍 **SR-IOV 路径**，这是 NVIDIA 对当前数据中心 GPU 唯一支持的模型。提及 mdev 仅出于完整性考虑；对于 Pascal 至 Ampere 架构，请参阅上游 NVIDIA GPU Operator 文档。

## 前置条件

- 一块支持 SR-IOV vGPU 的 Ada Lovelace 或更新架构的 NVIDIA GPU（如 L4、L40、L40S 等）。
- Ubuntu 24.04 宿主机操作系统。如果上游 `gpu-driver-container` 仓库中提供了匹配的 `vgpu-manager/` Dockerfile，较旧的 Ubuntu 版本同样适用。**不建议将 Talos Linux 用于 vGPU**：NVIDIA 不公开发布 vGPU 客户机驱动（需要 NVIDIA Enterprise Portal 访问权限），且 Sidero 在[关闭 siderolabs/extensions#461](https://github.com/siderolabs/extensions/issues/461) 时明确指出，除非 NVIDIA 更改许可条款或提供获取、测试与分发该软件的途径，否则无法支持 vGPU。因此，在不违反 EULA 维护私有分支的情况下，无法构建内置该驱动的 Talos 系统扩展。
- KubeVirt v1.9.0 或更高版本（平台已内置该版本）。[kubevirt/kubevirt#16890](https://github.com/kubevirt/kubevirt/pull/16890)（“vGPU: SRIOV support”）在 v1.9.0 中发布；v1.8.x 及更早版本不包含该功能，且无向后移植计划。
- NVIDIA vGPU Software 或 NVIDIA AI Enterprise 订阅（`.run` 安装包不可再分发）。
- 可访问的 NVIDIA Delegated License Service（DLS）实例以及匹配的 `client_configuration_token.tok` 文件。

## 变体

`gpu-operator` 软件包提供三种变体。本文以 vGPU 为重点，但变体清单为共用概念。

- **`default`**——直通模式（`vfio-pci`）。整块 GPU 独占分配给单台虚拟机。此模式支持 Talos；内核模块为开源的 `vfio-pci`，宿主机上无需专有驱动。如果宿主机上已通过 apt 预装了 NVIDIA 驱动，该变体将无法完成部署——请参阅 [在预装 NVIDIA 驱动的宿主机上 GPU 直通失败](/docs/v1.7/operations/troubleshooting/gpu-operator-host-driver/)。
- **`vgpu`**——SR-IOV vGPU 模式。单块物理 GPU 被切分为多个 VF，每个 VF 绑定一个 vGPU 配置文件，客户机将其识别为独立 GPU。
- **`container`**——在已提供 NVIDIA 驱动和 `nvidia-container-toolkit` 的宿主机上，通过标准 NVIDIA 设备插件运行容器化 GPU 工作负载（CUDA Pod、机器学习训练）。它与上述两种虚拟机变体正交，不会将 GPU 传递给 KubeVirt 虚拟机。请参阅 [容器化 GPU 工作负载](/docs/v1.7/operations/gpu-container-workloads/)。

## 构建 vGPU Manager 镜像

必须从 NVIDIA 获取专有的 vGPU Manager 驱动，并将其打包为供 gpu-operator chart 拉取的容器镜像——运行时不会直接从原始 `.run` 文件安装。该构建路径由 NVIDIA 维护；其 [`gpu-driver-container`](https://github.com/NVIDIA/gpu-driver-container) 仓库在 `vgpu-manager/<os>/` 目录下提供各操作系统的 Dockerfile，是构建参数、基础镜像及受支持操作系统版本的权威参考。请按照该仓库中的 README 操作。

所需的专有 `.run` 文件为 **Linux KVM** 版本，而非 Ubuntu KVM `.deb` 包（后者仅提供面向标准内核的预编译模块）。你可以在拥有 NVIDIA AI Enterprise 或 vGPU 订阅的前提下，从 [NVIDIA Licensing Portal](https://ui.licensing.nvidia.com) 下载该文件。

{{< warning >}}

**EULA 提示：** 切勿将构建出的镜像推送到公开可读的镜像仓库。请使用私有镜像仓库——集群内作为非代理项目运行的 Harbor 是一个不错的选择。

{{< /warning >}}

## 使用 vgpu 变体进行部署

当 `cozystack.gpu-operator` 位于 `bundles.enabledPackages` 中且设置了 `bundles.iaas.gpuOperatorVariant: vgpu` 时，平台的 `iaas` 软件包组会部署 gpu-operator Package CR。由于 vGPU Manager 镜像属于专有软件且不可再分发，软件包组不提供默认标签——请按照上游 `gpu-driver-container` 指南构建容器镜像，并通过平台配置值提供私有镜像仓库坐标：

```yaml
bundles:
  iaas:
    enabled: true
    gpuOperatorVariant: vgpu
  enabledPackages:
  - cozystack.gpu-operator

gpu:
  vgpuManager:
    repository: registry.example.com/nvidia
    image: vgpu-manager
    version: "595.58.02-ubuntu24.04"
    # imagePullSecrets lives per-component (vgpuManager, driver,
    # validator, dcgmExporter, …). The value is a list of strings,
    # not [{name: ...}].
    imagePullSecrets:
    - nvidia-registry-secret
```

平台会将 `gpu.vgpuManager` 转发到生成的 gpu-operator Package CR 的 `components.gpu-operator.values.gpu-operator.vgpuManager` 中，从而在一处统一管理变体和镜像坐标。如果你需要覆盖 gpu-operator chart 中的其他配置（如 driver、validator、dcgmExporter 或自定义节点选择器），请手动编写名为 `cozystack.gpu-operator` 的 `Package` CR，包含完整的 `components.gpu-operator.values` 配置块，并将该名称加入 `bundles.disabledPackages`。手动编写的 Package CR 不会优先于软件包组生效：只要平台仍在输出该软件包的副本，下一次平台渲染就会覆盖你手动编写的内容。

`nvidia-registry-secret` 必须是预先在 `cozy-gpu-operator` 命名空间中创建的 docker-registry 类型 Secret。

验证 DaemonSet 正在运行，并且每个 GPU 节点均已加载 `nvidia.ko`：

```bash
kubectl -n cozy-gpu-operator get pods -l app=nvidia-vgpu-manager-daemonset
kubectl -n cozy-gpu-operator exec -it <pod> -- nvidia-smi
```

`nvidia-smi` 应列出物理 GPU，并显示 `Host VGPU Mode : SR-IOV`。

## 配置文件分配（SR-IOV 路径）

{{< caution >}}

**`vgpu` 变体在 Ada 及更新架构上仍处于实验阶段，且未自带配置文件分配循环。** NVIDIA 的 `vgpu-device-manager` 会遍历 `/sys/class/mdev_bus/`，而该路径在 Ada 及更新架构上并不存在——该 DaemonSet 会报错 “no parent devices found for GPU at index '0'”，因此在 `values-vgpu.yaml` 中默认禁用。在支持 SR-IOV 的控制器发布之前，配置文件分配属于带外操作，且每次节点重启后都必须重新执行（PCIe 重新枚举时 `current_vgpu_type` 会重置为 0）。未执行此步骤时，`permittedHostDevices.pciHostDevices` 会报告零可分配资源，任何虚拟机都无法申请 vGPU。**在建立自动化配置文件分配机制之前，请勿在生产环境中部署 `vgpu` 变体**——通常可通过一个轻量级 DaemonSet 在启动时读取 ConfigMap（`<bus-id> = <profile-id>`）并写入对应的 `current_vgpu_type` 文件来实现。

{{< /caution >}}

加载 `nvidia.ko` 后，驱动会启用 SR-IOV（每块 L40S 默认提供 16 个 VF）。每个 VF 都需要将 vGPU 配置文件写入其 sysfs：

```bash
# from inside the nvidia-vgpu-manager-daemonset pod (privileged, hostPID)
echo 1155 > /sys/bus/pci/devices/0000:02:00.5/nvidia/current_vgpu_type
```

每个 VF 支持的数字配置文件 ID 可按如下方式查看：

```bash
cat /sys/bus/pci/devices/0000:02:00.5/nvidia/creatable_vgpu_types
```

对于 Pascal 至 Ampere 架构的 GPU（V100、T4、A100、A30），仍然适用 mdev 模型。只需在你的 Package CR 覆盖配置中将 `vgpuDeviceManager.enabled: true` 打开——NVIDIA 的设备管理器在这些卡上可以正常工作。

## KubeVirt 配置

当 `cozystack.gpu-operator` 位于 `bundles.enabledPackages`（且未同时出现在 `bundles.disabledPackages`）中，并且 `bundles.iaas.gpuOperatorVariant` 为 `default` 或 `vgpu` 时，平台会自动将所选 GPU 变体同步到 `KubeVirt` CR 中，无需手动执行 `kubectl patch`。`container` 变体不会配置任何 KubeVirt 关联：它保持宿主机驱动绑定，因此不会将 GPU 分配给虚拟机。

如果你选择退出软件包组管理并直接手动编写 `cozystack.gpu-operator` Package CR（通常是为了应用软件包组未暴露的覆盖项），平台将**不会**自动向 KubeVirt CR 中注入 `HostDevices` 或 `permittedHostDevices`。在这种情况下，你还需要手动编写一个 `cozystack.kubevirt` Package CR，配置 `components.kubevirt.values.extraFeatureGates: [HostDevices]` 及相应的 `permittedHostDevices` 块。下文记录的 `.gpu` 逃生口配置结构仅适用于软件包组托管模式。这两个手动编写的 Package CR 的名称都必须加入 `bundles.disabledPackages`：iaas 软件包组在每次渲染时都会输出 `cozystack.kubevirt`，只要 `cozystack.gpu-operator` 仍在 `bundles.enabledPackages` 中也会在每次渲染时输出它，并且该渲染会直接替换而非合并手动编写的 spec。

- `developerConfiguration.featureGates` 会自动追加 `HostDevices`（当前 KubeVirt 将其与 `GPU` 特性门控拆分；若缺少该门控，准入 Webhook 会拒绝包含 `spec.template.spec.domain.devices.hostDevices` 的请求）。
- 当 `bundles.iaas.gpuOperatorVariant: default`（软件包默认值）且 `gpu.replaceDefaults` 保持 `false` 时，`permittedHostDevices.pciHostDevices` 会从 [cozystack 仓库](https://github.com/cozystack/cozystack) 中的 `packages/core/platform/files/gpu-passthrough-defaults.yaml` 填充。该表涵盖 Hopper（H100/H200）、Ada Lovelace（L4/L40/L40S）、Ampere（A100 PCIe/SXM、A40、A30、A10）、Turing（T4）和 Volta（V100/V100S）。所有条目均带有 `externalResourceProvider: true`，因为资源名称由 `nvidia-sandbox-device-plugin` 提供，而非 KubeVirt 内置设备插件。
- 当 `bundles.iaas.gpuOperatorVariant: vgpu` **且** `gpu.vgpuDeviceManager.enabled: true` 时，`permittedHostDevices.mediatedDevices` 会从 `packages/core/platform/files/gpu-vgpu-defaults.yaml` 填充。该开关默认为 `false`，因此默认的 vgpu 集群不会附带任何 mdev 表（原因见 [配置文件分配](#profile-assignment-sr-iov-path) 下的警示），设置 `gpu.replaceDefaults: true` 同样会禁用它。该列表仅按配置文件名称（`mdevNameSelector`）*暴露* 由 GPU Operator 的 vGPU Device Manager 在节点上*创建* 的 mdev；平台不提供数字形式的 `mediatedDevicesConfiguration` 默认值（这些 `nvidia-NNN` 类型 ID 属于与具体 SKU 和驱动版本绑定的 sysfs 索引，不具备通用可移植性——仅当你希望由 KubeVirt 而非 Device Manager 创建 mdev 时，才应自行填入在宿主机上验证过的 ID 来设置 `.gpu.mediatedDevicesConfiguration`）。内置初始集合涵盖 Pascal 至 Ampere 的 mdev 配置文件（A100-40C/80C、A40-24Q/48Q、A30-24C、A10-24Q、V100D-32C、T4-16Q），与上游 `vgpu-device-manager` 遍历 `/sys/class/mdev_bus/` 所支持的系列范围一致。Ada Lovelace 和 Blackwell SR-IOV vGPU 不在 chart 默认列表范围内；请通过下方的用户覆盖项来通告这些 VF。

### 扩展或替换默认设备表

平台在 `.gpu` 下暴露了三个配置项：

```yaml
gpu:
  # Extend the platform defaults with cluster-specific entries. Read by
  # the two VM variants only; the container variant reads neither key.
  # pciHostDevices is read in both of them — it feeds the passthrough
  # (vfio-pci) path AND the post-kubevirt#16890 SR-IOV vGPU VF path on
  # Ada Lovelace / Blackwell. mediatedDevices is read in vgpu alone, for
  # the pre-#16890 mdev path on Pascal–Ampere; the passthrough variant
  # ignores it. Both render into the same KubeVirt CR.
  permittedHostDevices:
    pciHostDevices:
    - pciVendorSelector: "10DE:26B9"   # L40S, advertised as a VF for SR-IOV vGPU
      resourceName: nvidia.com/L40S-24Q
      # externalResourceProvider is intentionally omitted here: after
      # kubevirt/kubevirt#16890, virt-handler's in-tree device plugin
      # advertises the resource directly, no sandbox plugin in the loop.
    mediatedDevices: []
  # mediatedDevicesConfiguration makes KubeVirt itself create mdevs (vgpu
  # mode). No platform default: mdev creation is normally delegated to the
  # vGPU Device Manager (name-based), and these mediatedDeviceTypes are
  # host/driver-specific nvidia-NNN sysfs indices (look yours up via
  # /sys/bus/pci/devices/<BDF>/mdev_supported_types/*/name). Set this only
  # to opt into KubeVirt-driven creation; mergeOverwrite REPLACES a
  # supplied top-level key wholesale.
  mediatedDevicesConfiguration: {}
  # Wipe the platform defaults entirely and ship only the cluster's
  # curated lists. Useful for non-NVIDIA-only clusters and strict
  # allowlist requirements.
  replaceDefaults: false
```

`replaceDefaults: false`（默认值）会将用户条目追加到 NVIDIA 默认列表之后。`replaceDefaults: true` 会彻底移除 NVIDIA 默认表——如果此时未提供自定义的 `pciHostDevices` 或 `mediatedDevices` 列表，渲染出的 KubeVirt CR 将不包含 `permittedHostDevices` 块，准入 Webhook 会拒绝所有 GPU 虚拟机。

### 来自 `nvidia-sandbox-device-plugin` 的资源名称

`gpu-passthrough-defaults.yaml` 中的 `resourceName` 字符串即 `nvidia-sandbox-device-plugin`（`nvcr.io/nvidia/kubevirt-gpu-device-plugin`）所通告的名称：它会机械地从设备的 PCI-IDs 数据库名称派生出该标识符——先转为大写，将 `/`、`.` 和空白字符替换为 `_`，再移除其余非字母数字字符（如 `[` 和 `]`）。因此 `TU104GL [Tesla T4]` 会变为 `nvidia.com/TU104GL_TESLA_T4`，`GA100GL [A30 PCIe]` 会变为 `nvidia.com/GA100GL_A30_PCIE`——该标识符保留了 PCI-IDs 字符串中的所有词元（如 `GL` 核心后缀、Turing 和 Volta 上的 `Tesla` 品牌名、外形规格、显存容量），而非简洁的 `<arch>_<model>`。由于名称随插件镜像内置的 pci.ids 快照变化，不同版本的插件构建可能会发布不同字符串——请使用 `kubectl describe node <node> | grep nvidia.com/` 检查，并通过 `.gpu.permittedHostDevices.pciHostDevices` 覆盖（或设置 `replaceDefaults: true` 清空默认表后自行维护）。PCI 厂商 ID 和设备 ID 本身在不同驱动版本间保持稳定。

### Ada Lovelace 及更新架构上的 SR-IOV PF 与 VF

在 L40S 及其他 Ada Lovelace 显卡上，SR-IOV VF 报告的 PCI 设备 ID 与 PF 相同——在宿主机上运行 `lspci -nn -d 10de:` 会看到两者均显示 `[10de:26b9]`。`virt-handler` 会通过“是否为 VF 且已配置 vGPU 配置文件”来区分它们，因此单个 `pciVendorSelector` 就能精准匹配目标设备集合。不要直接假定所有型号皆如此，请先在你的具体 GPU 上核实——部分其他架构代际会为 PF 和 VF 分配不同的 ID。

当资源由 `virt-handler` 的内置设备插件通告时（即 kubevirt#16890 之后的 SR-IOV 路径），**无需**设置 `externalResourceProvider: true`。平台直通默认列表包含该标志，是因为直通路径由外部 sandbox 插件驱动。

### 验证可分配容量

```bash
kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{": "}{.status.allocatable.nvidia\.com/L40S-24Q}{"\n"}{end}'
```

## 许可（DLS）

vGPU 17/20 使用 NVIDIA Delegated License Service（DLS）。`gridd.conf` 中旧版的 `ServerAddress=` 和 `ServerPort=7070` 配置行不再起主导作用——运行在**客户机内部**的 `nvidia-gridd` 会直接从 ClientConfigToken 文件中读取 DLS 端点。

宿主机上的 vGPU Manager DaemonSet 不会申请许可证——它只负责启用 SR-IOV 并加载 `nvidia.ko`。许可证完全由客户机消耗。gpu-operator chart 的 `driver.licensingConfig.secretName` 会将 Secret 挂载到**宿主机上的驱动 Pod** 中，对 SR-IOV vGPU 毫无作用；请勿通过该参数传递许可 Secret。

正确做法是通过 cloud-init 或 containerDisk 覆盖层将令牌和 `gridd.conf` 下发到客户机：

```yaml
# inside the VirtualMachine cloudInitNoCloud userData
write_files:
- path: /etc/nvidia/ClientConfigToken/client_configuration_token.tok
  # 0744 follows NVIDIA's recommendation in the Virtual GPU Software
  # Licensing User Guide ("Configuring a Licensed Client on Linux"):
  # nvidia-gridd does not necessarily run as the file owner.
  # https://docs.nvidia.com/vgpu/latest/grid-licensing-user-guide/
  permissions: '0744'
  encoding: b64
  content: <base64 token>
- path: /etc/nvidia/gridd.conf
  permissions: '0644'
  content: |
    # FeatureType selects which vGPU Software license the guest requests.
    # 0 — unlicensed state (no license requested; Q profiles run in
    #     reduced mode after the grace period).
    # 1 — NVIDIA vGPU. The driver auto-selects the correct license
    #     type from the configured vGPU profile (Q → vWS, B → vPC,
    #     A → vCS / Compute). Use this for SR-IOV vGPU profiles.
    # 2 — explicitly NVIDIA RTX Virtual Workstation.
    # 4 — explicitly NVIDIA Virtual Compute Server.
    FeatureType=1
```

在客户机内部验证激活状态：

```bash
nvidia-smi -q | grep 'License Status'
# License Status   : Licensed
```

如果客户机超过数分钟仍显示 `Unlicensed (Unrestricted)`，请执行 `journalctl _COMM=nvidia-gridd` 检查与令牌中内嵌 DLS 端点之间的握手错误。

### 从 chart v25.x 迁移

上游已弃用 `driver.licensingConfig.configMapName`，改用 `driver.licensingConfig.secretName`。旧字段目前仍可使用，但会在渲染时输出弃用警告。如果你现有的 `Package` CR 通过 `configMapName` 设置了许可引用，请在此次升级时将其切换为 `secretName`——Secret 中的内容（`gridd.conf` 和 ClientConfigToken）无需更改。这仅适用于通过 gpu-operator chart 驱动宿主机侧许可的直通部署；如前所述，SR-IOV vGPU 完全不使用宿主机侧许可开关。

## VirtualMachine 示例

`hostDevices` 和 `gpus` 均可接受该资源（上游 KubeVirt API 同时解析 PCI 和中介设备池），但惯例是使用 `hostDevices` 进行 VF 形式的 PCI 直通：

```yaml
apiVersion: kubevirt.io/v1
kind: VirtualMachine
metadata:
  name: vgpu-smoke
  namespace: tenant-example
spec:
  runStrategy: Always
  template:
    spec:
      domain:
        cpu:
          cores: 4
        memory:
          guest: 8Gi
        devices:
          disks:
          - name: rootdisk
            disk:
              bus: virtio
          interfaces:
          - name: default
            masquerade: {}
          hostDevices:
          - name: gpu0
            deviceName: nvidia.com/L40S-24Q
      networks:
      - name: default
        pod: {}
      volumes:
      - name: rootdisk
        # A 2.4 GiB containerDisk overlay is too small to install
        # the GRID guest driver in-place. Use a CDI DataVolume of
        # 20 GiB+ in production.
        containerDisk:
          image: quay.io/containerdisks/ubuntu:24.04
```

在客户机内部通过 `.run` 文件安装 GRID 驱动——注意是客户机版（GUEST）`.run`，与宿主机上的 `vgpu-kvm` 包不同——安装完成后，`nvidia-smi` 应报告所配置的配置文件：

```text
| 0  NVIDIA L40S-24Q                Off |   00000000:0E:00.0 Off |                    0 |
|        17 MiB / 24576 MiB    P0    Default                                                |
```

## 配置文件参考（L40S）

L40S 支持完整的 Q（RTX vWS）、B（vPC）和 A（vCS / 计算）配置文件系列。数字 ID 由驱动提供，可在 `creatable_vgpu_types` 中查看：

| 配置文件 | 显存容量 | 每块 L40S 最大实例数 | 适用场景 |
| --- | --- | --- | --- |
| L40S-1Q | 1 GB | 48 | 轻度 3D / VDI |
| L40S-2Q | 2 GB | 24 | 中度 3D / VDI |
| L40S-4Q | 4 GB | 12 | 重度 3D / VDI |
| L40S-6Q | 6 GB | 8 | 专业 3D |
| L40S-8Q | 8 GB | 6 | AI / ML 推理 |
| L40S-12Q | 12 GB | 4 | AI / ML 训练 |
| L40S-24Q | 24 GB | 2 | 大型 AI 工作负载 |
| L40S-48Q | 48 GB | 1 | 等效整卡 GPU |

其他 GPU 系列的对应表格请参阅 [NVIDIA Virtual GPU Software 文档](https://docs.nvidia.com/grid/latest/grid-vgpu-user-guide/)。

## 操作系统支持概览

`container` 列假定宿主机已通过发行版包管理器预装了 NVIDIA 驱动和 `nvidia-container-toolkit`，且已在 containerd 中注册了 `nvidia` 运行时。在 `driver.enabled=false` 时，Operator 会从标准路径使用宿主机预装驱动，因此标准 apt 安装无需覆盖 `hostPaths.driverInstallDir`。Talos 将驱动安装在非标准前缀路径下，Operator 无法在默认路径找到它——请参阅 [cozystack 仓库](https://github.com/cozystack/cozystack) 中的 `packages/system/gpu-operator/examples/`，了解带有兼容 DaemonSet 及显式 `hostPaths.driverInstallDir` 覆盖项的 Talos 专用方案。

| 宿主机操作系统 | 直通（`default`） | vGPU（`vgpu`） | 容器（`container`） |
| --- | --- | --- | --- |
| Ubuntu 24.04 | ⚠️ 上游支持，但宿主机不能通过 apt 预装任何 NVIDIA 驱动——请参阅 [宿主机驱动恢复](/docs/v1.7/operations/troubleshooting/gpu-operator-host-driver/) | ✅ 上游支持（`vgpu-manager/ubuntu24.04`） | ✅ 通过 apt 安装驱动及 nvidia-container-toolkit |
| Ubuntu 22.04 | ⚠️ 与 24.04 相同的洁净宿主机要求 | ✅ | ✅ |
| Ubuntu 20.04 | ⚠️ 与 24.04 相同的洁净宿主机要求 | ✅ | ✅ |
| Ubuntu 26.04 | ⚠️ 与 24.04 相同的洁净宿主机要求，另需针对 usr-merge 的 `nvidia-driver` 补丁（细节待定） | ⚠️ 需同一补丁并自行维护 Dockerfile 分支 | ✅ |
| Talos Linux | ✅（开源 `vfio-pci`；Talos 镜像不含宿主机 NVIDIA 软件栈，因此天然满足洁净宿主机检查） | ❌ NVIDIA 未授予专有 `.run` 文件的再分发权利 | ⚠️ 宿主机驱动位于非标准前缀路径——请以 `examples/values-native-talos.yaml` 作为起点 |
