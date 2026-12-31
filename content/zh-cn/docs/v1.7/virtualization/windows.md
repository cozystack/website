---
title: 在 Cozystack 中运行 Windows 虚拟机
linkTitle: Windows 虚拟机
description: 在 Cozystack 中运行 Windows 虚拟机
weight: 50
aliases:
- /docs/v1.7/operations/virtualization/windows
source_digest: sha256:004c62355bc655d64807bdc07843499761e6bbada5d6debebe8cc0cbe10fd975
l10n: mt
translation_review: auto-reviewed
---

Cozystack 支持运行 Windows 虚拟机。
本指南介绍引导并运行 Windows 操作系统虚拟机所需的前置条件与操作步骤。


## 前置条件

-   Windows 安装 ISO 镜像。
-   Virtio 驱动 ISO 镜像。
-   已在本地环境中[安装 KubeVirt 客户端 `virtctl`](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/)，
    并配置为指向你的租户命名空间。
-   Cozystack v0.34.2 或更高版本。

## 安装步骤

创建运行 Windows 操作系统的虚拟机需要先创建 `VMDisk` 对象，
然后再创建 `VMInstance`。

### 1. 创建 VMDisk 对象

你需要准备**三块磁盘**：

1.  **安装 ISO**——光驱类型。
2.  **Virtio 驱动 ISO**——光驱类型。
3.  **系统盘**——非光驱类型。

以下示例使用最低推荐容量的存储卷。

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: win2k25-iso
spec:
  source:
    http:
      url: https://software-static.download.prss.microsoft.com/dbazure/888969d5-f34g-4e03-ac9d-1f9786c66749/26100.1742.240906-0331.ge_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso
  optical: true
  storage: 6Gi
  storageClass: replicated
---
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: virtio-drivers
spec:
  source:
    http:
      url: https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso
  optical: true
  storage: 1Gi
  storageClass: replicated
---
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: win2k25-system
spec:
  optical: false
  storage: 50Gi
  storageClass: replicated
```

### 2. 创建 VMInstance

选择一个**支持 Virtio** 的实例配置文件，并挂载空的系统盘。
可从以下 Virtio 配置文件中选择：

```text
windows.10.virtio
windows.11.virtio
windows.2k16.virtio
windows.2k19.virtio
windows.2k22.virtio
windows.2k25.virtio
```

按以下示例创建 `VMInstance` 对象：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMInstance
metadata:
  name: win2k25-demo
spec:
  running: true
  instanceType: "u1.xlarge"
  instanceProfile: windows.2k25.virtio # picked from the list above
  disks:
    - name: win2k25-system
    - name: win2k25-iso
    - name: virtio-drivers
```

### 3. 安装 Windows

1.  使用 `virtctl` 客户端打开控制台：

    ```bash
    virtctl vnc vm-instance-win2k25-demo
    ```

2.  按常规流程推进 Windows 安装向导。

3.  当提示 **“你想将 Windows 安装在哪里？”（Where do you want to install Windows?）** 时，选择 **加载驱动程序（Load driver）**，
    然后浏览至 Virtio 光盘目录，例如 `E:\viostor\amd64\`。

4.  虚拟磁盘显示出来后，继续完成安装并等待 Windows 重启。

5.  首次重启完成后，从 VMInstance 上卸载 Windows 安装盘（`win2k25-iso`）和 Virtio 驱动盘（`virtio-drivers`）。


## 转换现有的 Windows 镜像

如果你已有在 VMware、Hyper-V 或其他云平台生成的 Windows 磁盘，
可以按照以下步骤使其在 Cozystack 中支持 Virtio。


### 1. 为 Virtio 驱动创建临时占位 VMDisk

创建一个临时占位 VMDisk，用于辅助触发 Virtio 驱动的安装：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: dummy-disk-for-virtio
spec:
  optical: false
  storage: "1Gi"
  storageClass: "replicated"
```

### 2. 使用非 Virtio 总线启动系统盘

创建 `VMInstance` 时，将系统盘的总线指定为 `sata`，同时不指定占位盘的总线——
占位盘将因此默认使用 Virtio SCSI 总线。
你也可以一并挂载 Virtio ISO，以简化驱动安装。

```yaml
spec:
  instanceProfile: windows.2k25.virtio
  disks:
    - name: win2k19-system
      bus: sata
    - name: dummy-disk-for-virtio
    - name: virtio-drivers
      bus: sata
```


### 3. 安装 Virtio 存储驱动

按以下步骤安装 Virtio 驱动：

1.  在客户机内挂载 `virtio-win.iso`。
2.  运行安装向导以安装驱动。
3.  确认驱动安装成功：
    1.  打开设备管理器（Device Manager）。
    2.  你应能看到一个旁带感叹号图标的 SCSI 设备。
    3.  如果驱动尚未安装，右键点击该设备并选择**更新驱动程序（Update Driver）**。
    4.  选择**手动从列表中选择要安装的硬件（Install the hardware that I manually select from a list）**，接着选择**显示所有设备（Show All Devices）**，再点击**下一步（Next）**。
    5.  点击**从磁盘安装…（Have Disk…）**，浏览选择 `.inf` 文件，并完成向导。

或者，也可以直接在文件资源管理器中右键点击 `.inf` 文件并选择**安装（Install）**。

### 4. 切换至 Virtio 总线

驱动安装完成后，即可切换至 Virtio 总线。
操作步骤如下：

1.  关闭虚拟机电源。
2.  编辑 `VMInstance`，从系统盘配置中移除 `bus: sata` 行，并移除占位盘：

    ```yaml
    spec:
      disks:
        - name: win2k19-system
        #  bus: sata
        #- name: dummy-disk-for-virtio
    ```

3.  应用清单并重新开启虚拟机电源。此时 Windows 应能通过 Virtio 正常启动。
4.  现在可以删除临时占位盘：

    ```bash
    kubectl delete vmdisk dummy-disk-for-virtio
    ```

## 网络 MTU 注意事项

Cozystack 会将每个虚拟网卡（vNIC）的 MTU 大小设为 1400。
Windows 只有在使用 VirtioNet 时才能正确识别该值；
若使用传统网卡驱动，可能会出现丢包现象。

要强制 Windows 使用 1400 的 MTU，请在 PowerShell 中运行以下命令：

```powershell
# List interfaces
Get-NetIPInterface

# Set MTU permanently
Set-NetIPInterface -InterfaceAlias "Ethernet Instance 0" -NlMtuBytes 1400
```

强烈建议使用 Virtio 配置文件。
