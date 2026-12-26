---
title: 运行启用 GPU 直通的虚拟机
linkTitle: GPU 直通
description: 运行启用 GPU 直通的虚拟机
weight: 40
aliases:
- /docs/v1.7/operations/virtualization/gpu
source_digest: sha256:7cbb6b2f3474c139f24f0c41b0c45833a1b8cf6433857bc849157489c54992e2
l10n: mt
translation_review: auto-reviewed
---

本节演示如何使用 Cozystack 部署启用 GPU 直通（GPU passthrough）的虚拟机。
首先，部署 GPU Operator 以配置工作节点的 GPU 直通环境；
然后，部署一台请求 GPU 资源的 [KubeVirt](https://kubevirt.io/) 虚拟机。

默认情况下，为了提供 GPU 直通能力，GPU Operator 会部署以下组件：

- **VFIO Manager**：将节点上的所有 GPU 绑定至 `vfio-pci` 驱动。
- **Sandbox Device Plugin**：发现直通 GPU 并将其通告给 kubelet。
- **Sandbox Validator**：验证其他操作数（operand）组件的状态。

## 前置条件

- 至少包含一个配备 GPU 的节点的 Cozystack 集群。
- 已安装 `kubectl` 并配置好集群访问凭据。

## 1. 安装 GPU Operator

请按以下步骤操作：

1.  显式为工作节点打上 GPU 直通工作负载标签：

    ```bash
    kubectl label node <node-name> --overwrite nvidia.com/gpu.workload.config=vm-passthrough
    ```

2.  将 GPU Operator 添加到平台 Package 的已启用包列表中：

    ```bash
    kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
      -p '[{"op": "add", "path": "/spec/components/platform/values/bundles/enabledPackages/-", "value": "cozystack.gpu-operator"}]'
    ```

    这将部署相应的组件（操作数）。

3.  确认所有 Pod 均处于运行状态，且 `sandbox-validator` 组件验证通过：

    ```bash
    kubectl get pods -n cozy-gpu-operator
    ```

    示例输出（实际 Pod 名称可能不同）：

    ```console
    NAME                                            READY   STATUS    RESTARTS   AGE
    ...
    nvidia-sandbox-device-plugin-daemonset-4mxsc    1/1     Running   0          40s
    nvidia-sandbox-validator-vxj7t                  1/1     Running   0          40s
    nvidia-vfio-manager-thfwf                       1/1     Running   0          78s
    ```

要验证 GPU 绑定状态，请使用 `kubectl node-shell -n cozy-system -x` 或 `kubectl debug node` 进入节点并运行：

```bash
lspci -nnk -d 10de:
```

`vfio-manager` Pod 会将节点上的所有 GPU 绑定至 `vfio-pci` 驱动。示例输出：

```console
3b:00.0 3D controller [0302]: NVIDIA Corporation Device [10de:2236] (rev a1)
       Subsystem: NVIDIA Corporation Device [10de:1482]
       Kernel driver in use: vfio-pci
86:00.0 3D controller [0302]: NVIDIA Corporation Device [10de:2236] (rev a1)
       Subsystem: NVIDIA Corporation Device [10de:1482]
       Kernel driver in use: vfio-pci
```

`sandbox-device-plugin` 会发现这些资源并通告给 kubelet。
在此示例中，该节点显示有两块 A10 GPU 可供分配：

```bash
kubectl describe node <node-name>
```

示例输出：

```console
...
Capacity:
  ...
  nvidia.com/GA102GL_A10:         2
  ...
Allocatable:
  ...
  nvidia.com/GA102GL_A10:         2
...
```

{{% alert color="info" %}}
**说明：** 资源名称是通过组合 [PCI IDs 数据库](https://pci-ids.ucw.cz/v2.2/pci.ids)中的 `device` 和 `device_name` 字段构造而成的。
例如，A10 在数据库中的条目为 `2236  GA102GL [A10]`，因此生成的资源名称为 `nvidia.com/GA102GL_A10`。
{{% /alert %}}

## 2. KubeVirt 自动关联配置

当 `cozystack.gpu-operator` 位于 `bundles.enabledPackages` 中（且不在 `bundles.disabledPackages` 中），并且 `bundles.iaas.gpuOperatorVariant` 为 `default`（包默认值）或 `vgpu` 时，Cozystack 会自动将所选 GPU 变体同步到 `KubeVirt` 自定义资源（CR）中，无需再手动执行 `kubectl edit kubevirt`。`container` 变体不会触发此类关联：它会保留宿主机驱动绑定，因此 GPU 无法分配给虚拟机（参见[容器化 GPU 工作负载](/docs/v1.7/operations/gpu-container-workloads/)）。

具体而言，平台会自动注入以下配置：

- 将 `HostDevices` 注入 `spec.configuration.developerConfiguration.featureGates`（当前版本的 KubeVirt 将其与 `GPU` 特性门控拆分；若缺少此项，准入 Webhook 会拒绝 `domain.devices.hostDevices`）。
- 注入一份开箱即用的 `spec.configuration.permittedHostDevices.pciHostDevices` 列表（在默认的 `gpuOperatorVariant: default` 即 `vfio-pci` 直通模式下渲染），覆盖常见的 NVIDIA 数据中心 GPU——包括 Hopper（H100、H200）、Ada Lovelace（L4、L40、L40S）、Ampere（A100 PCIe/SXM、A40、A30、A10）、Turing（T4）和 Volta（V100、V100S）。PCI `vendor:device` 对保持稳定；每个 `resourceName` 标识都由 `nvidia-sandbox-device-plugin` 根据显卡在 PCI-IDs 数据库中的名称自动推导——将名称转为大写，把 `/`、`.` 和空白字符替换为 `_`，再去除首尾的 `[` / `]`。因此该标识会完整保留 PCI-IDs 字符串中的所有标记（例如 `GL` 芯片后缀、Turing/Volta 上的 `Tesla` 品牌名、板卡形态、显存容量），而不是规整的 `<arch>_<model>`：`TU104GL [Tesla T4]` 会变为 `nvidia.com/TU104GL_TESLA_T4`，`GA100GL [A30 PCIe]` 会变为 `nvidia.com/GA100GL_A30_PCIE`，H200 SXM 则为 `nvidia.com/GH100_H200_SXM_141GB`。请使用 `kubectl describe node <node> | grep nvidia.com/` 确认节点实际通告的精确名称。每个条目均设置了 `externalResourceProvider: true`，因为这些资源由 sandbox 插件通告，而非由 KubeVirt 内置设备插件提供。

验证生成的 CR：

```bash
kubectl -n cozy-kubevirt get kubevirt kubevirt -o json \
  | jq '.spec.configuration | {featureGates: .developerConfiguration.featureGates, permittedHostDevices: .permittedHostDevices}'
```

{{% alert color="info" %}}

**我的 GPU 不在默认列表中——以前的 `kubectl edit kubevirt` 步骤去哪了？** 该步骤是刻意移除的。如今 `permittedHostDevices` 由 chart 模板托管并根据平台配置值持续调谐，手动修改线上 CR 无法持久生效：下次平台升级 kubevirt 发布版本（例如小版本更新）时，手动修改就会被覆盖。请改为通过 `.gpu.permittedHostDevices` 添加你的显卡——参见下方的[扩展或替换 NVIDIA 默认列表](#extending-or-replacing-the-nvidia-defaults)。如果你是从此前手动编辑过 CR 的旧版本升级而来，请先按照[从手动编辑的 KubeVirt CR 升级](#upgrading-from-a-hand-edited-kubevirt-cr)操作。

{{% /alert %}}

### 扩展或替换 NVIDIA 默认列表 {#extending-or-replacing-the-nvidia-defaults}

如果你的集群包含不在默认列表中的 GPU，或者当前版本的 `nvidia-sandbox-device-plugin` 生成了不同的 `resourceName`（请用 `kubectl describe node <node> | grep nvidia.com/` 核对），可通过平台配置值扩展默认列表：

```yaml
# Platform Package values
gpu:
  # Append (default) — your entries land alongside the NVIDIA table.
  # Set to true to drop the NVIDIA table entirely (useful for non-NVIDIA-only
  # clusters or strict allowlists). With replaceDefaults: true and an empty
  # list below, the rendered CR carries no permittedHostDevices block at all
  # and the admission webhook rejects every GPU VM — supply your own list.
  replaceDefaults: false
  permittedHostDevices:
    pciHostDevices:
    - pciVendorSelector: "10DE:2236"
      resourceName: nvidia.com/GA102GL_A10
      externalResourceProvider: true
```

如需**重新映射**已在 NVIDIA 默认列表中的某款显卡（例如为 `10DE:1EB8` 指定不同的 `resourceName`），切勿为同一个 `pciVendorSelector` 追加第二条记录——两条记录都会被渲染，导致 KubeVirt 对重复选择器的解析结果不确定。应将 `replaceDefaults: true` 并提供你所需的完整列表。

### 从手动编辑的 KubeVirt CR 升级 {#upgrading-from-a-hand-edited-kubevirt-cr}

早期的 Cozystack 版本将 `spec.configuration.permittedHostDevices` 留给运维人员手动编辑（`kubectl edit kubevirt`）。现在该字段由包组合（bundle）**接管**：升级后的首次调谐会用渲染出的 NVIDIA 默认列表覆盖你的手动条目。

升级前请执行以下操作：

1. 导出当前的条目：

   ```bash
   kubectl -n cozy-kubevirt get kubevirt kubevirt -o json \
     | jq '.spec.configuration.permittedHostDevices'
   ```

2. 将所有自定义条目迁移至平台 Package 配置值的 `.gpu.permittedHostDevices` 下（如果只想保留自定义列表而非追加到 NVIDIA 默认列表之后，请设置 `.gpu.replaceDefaults: true`）。

3. 逐一核对每个 `resourceName` 是否与节点实际通告的值一致。默认列表采用的是 `nvidia-sandbox-device-plugin` 根据各显卡 PCI-IDs 名称生成的标识（全大写，例如 Tesla T4 对应 `nvidia.com/TU104GL_TESLA_T4`），但不同插件版本或 PCI-IDs 数据库快照可能会生成不同的字符串：

   ```bash
   kubectl describe node <node> | grep nvidia.com/
   ```

`resourceName` 不匹配在平时不会报错，直到 GPU 虚拟机重启或迁移时才会被准入 Webhook 拒绝。

### 手动通过 Package CR 覆盖

如果你选择脱离包组合管理，直接手动编写 `cozystack.gpu-operator` Package CR（以应用包组合未暴露的自定义配置，如驱动设置、自定义节点选择器、validator 或 dcgmExporter 调优），平台将**不会**自动向 KubeVirt CR 注入 `HostDevices` 或 `permittedHostDevices`。在这种方式下，你需要同时创建一个 `cozystack.kubevirt` Package CR，在 `spec.components.kubevirt.values` 下配置 `extraFeatureGates` 和相应的 `permittedHostDevices`（Cozystack 的 `Package` 始终将组件值嵌套在 `spec.components.<name>.values` 下，而不是顶层的 `spec.values`）：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.kubevirt
spec:
  variant: default
  components:
    kubevirt:
      values:
        extraFeatureGates:
        - HostDevices
        permittedHostDevices:
          pciHostDevices:
          - pciVendorSelector: "10DE:2236"
            resourceName: nvidia.com/GA102GL_A10
            externalResourceProvider: true
```

当两种配置同时存在时，手动创建的 Package CR 覆盖路径优先级高于包组合渲染结果。

## 3. 创建虚拟机

现在可以创建虚拟机了。

1.  使用以下请求 `nvidia.com/GA102GL_A10` 资源的 VMI 清单创建一台示例虚拟机。

    **vmi-gpu.yaml**：

    ```yaml
    ---
    apiVersion: apps.cozystack.io/v1alpha1
    appVersion: '*'
    kind: VirtualMachine
    metadata:
      name: gpu
      namespace: tenant-example
    spec:
      running: true
      instanceProfile: ubuntu
      instanceType: u1.medium
      systemDisk:
        image: ubuntu
        storage: 5Gi
        storageClass: replicated
      gpus:
      - name: nvidia.com/GA102GL_A10
      cloudInit: |
        #cloud-config
        password: ubuntu
        chpasswd: { expire: False }
    ```

    ```bash
    kubectl apply -f vmi-gpu.yaml
    ```

    示例输出：
    ```console
    virtualmachines.apps.cozystack.io/gpu created
    ```

2.  验证虚拟机状态：

    ```bash
    kubectl get vmi
    ```

    ```console
    NAME                       AGE   PHASE     IP             NODENAME        READY
    virtual-machine-gpu        73m   Running   10.244.3.191   luc-csxhk-002   True
    ```

3.  登录虚拟机并确认其可以访问 GPU：

    ```bash
    virtctl console virtual-machine-gpu
    ```

    示例输出：
    ```console
    Successfully connected to vmi-gpu console. The escape sequence is ^]

    vmi-gpu login: ubuntu
    Password:

    ubuntu@virtual-machine-gpu:~$ lspci -nnk -d 10de:
    08:00.0 3D controller [0302]: NVIDIA Corporation GA102GL [A10] [10de:26b9] (rev a1)
            Subsystem: NVIDIA Corporation GA102GL [A10] [10de:1851]
            Kernel driver in use: nvidia
            Kernel modules: nvidiafb, nvidia_drm, nvidia
    ```

## 虚拟机的 GPU 共享

GPU 直通会将一整块物理 GPU 独占分配给单台虚拟机。如果需要在多台虚拟机之间共享同一块 GPU，则需要使用 **NVIDIA vGPU**。

### vGPU（虚拟 GPU）

NVIDIA vGPU 是目前唯一可用于生产环境的虚拟机 GPU 共享方案。根据 GPU 架构代数，宿主机侧存在两种模式：Pascal 至 Ampere 架构使用介导设备（mediated devices，mdev），Ada Lovelace 及更新架构使用 SR-IOV 虚拟功能（virtual functions）。有关配置 Profile 分配和 DLS 许可等完整步骤，请参阅[面向虚拟机的 NVIDIA vGPU](/docs/v1.7/virtualization/vgpu/)。

**前置要求：**
- NVIDIA vGPU 许可证（商业授权，需向 NVIDIA 购买）
- 在宿主机节点上安装 NVIDIA vGPU Manager

{{% alert color="info" %}}
**为何不能使用 MIG？** MIG（Multi-Instance GPU）可将一块 GPU 划分为多个隔离实例，但这些实例只是单个 PCIe 设备内的逻辑分区。VFIO 无法将其直接透传给虚拟机——MIG 仅适用于容器工作负载。要在虚拟机中使用 MIG，必须在 MIG 分区之上叠加 vGPU（仍然需要许可证）。
{{% /alert %}}

### 开源 vGPU（实验性）

NVIDIA 正在为 Linux 内核开发开源 vGPU 支持。合并进主线后，有望实现无需许可证的 GPU 共享。

- 当前状态：处于 RFC 阶段，尚未合并至 Linux 主线内核
- 硬件支持：Ada Lovelace 及更新架构（L4、L40 等）
- 参考资料：[Phoronix 公告](https://www.phoronix.com/news/NVIDIA-Open-GPU-Virtualization)、[内核补丁](https://lore.kernel.org/all/20240922124951.1946072-1-zhiw@nvidia.com/)
