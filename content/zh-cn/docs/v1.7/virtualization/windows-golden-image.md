---
title: 使用 Packer 构建 Windows 黄金镜像
linkTitle: Windows 黄金镜像
description: 如何使用 Packer 构建自定义 Windows Server 黄金镜像（预装软件、自动登录、RDP）并将其注册为 Cozystack 中的可复用虚拟机镜像。
weight: 55
source_digest: sha256:8eef648aaff396c9bd5d92c532c3a523622646fb28bd4a1791d9ddbc9c4a0f92
l10n: mt
translation_review: auto-reviewed
---

[运行 Windows 虚拟机](/docs/v1.7/virtualization/windows/) 介绍了如何手动引导并安装 Windows 虚拟机（包括安装 Virtio 驱动）。本指南是其自动化版本：使用 [Packer](https://www.packer.io/) 将 Windows Server 安装过程以及你的软件和配置打包成**一个可复用的镜像**，从而让每台虚拟机直接从预配置好的磁盘克隆启动，无需从头安装。

[黄金镜像](/docs/v1.7/virtualization/vm-image/) 指南介绍的是从 HTTP(S) URL 缓存的*命名*镜像——包括 `vm-default-images` 集合以及通过 `cdi_golden_image_create.sh` 添加的自定义条目。该模式适用于本身已作为单个可下载磁盘文件存在的云镜像（大多数 Linux 云镜像均如此）。而自定义 Windows 镜像无法表示为简单的下载 URL，因此需要借助 Packer 的 KubeVirt 构建器来构建、捕获配置好的磁盘，再注册该磁盘。

## 适用场景

- 镜像需要预装软件或内嵌配置（应用、驱动、代理程序、自动登录），仅靠裸云镜像 URL 无法满足需求。
- 安装程序需要交互操作或涉及许可限制，无法完全脚本化。
- 希望准备一块配置完成的 Windows 磁盘供多台虚拟机克隆，避免逐台重新安装。

如果所需的只是一个可通过 URL 访问的原生、未修改基础镜像，建议改用更简单的 [`vm-default-images`](/docs/v1.7/virtualization/vm-image/) 方式。

## 前置条件

- 已安装 `packer`。
- 指向目标集群的 `KUBECONFIG`，并具有访问某个租户命名空间（例如 `tenant-root`）的权限。
- 已将 Windows 安装 ISO 预置为 DataVolume，以便构建器从中引导：

```bash
kubectl apply -f win2022-iso-dv.yaml
```

下方 Packer `source` 块中的 `iso_volume_name` 必须与此清单创建的 DataVolume 的 `metadata.name` 一致。

## KubeVirt 构建器插件

Packer 通过 **KubeVirt 构建器**在集群上创建虚拟机——即已发布的插件 [`github.com/hashicorp/kubevirt`](https://github.com/hashicorp/packer-plugin-kubevirt)，该插件为 Linux 和 Windows 提供 `kubevirt-iso` 构建器。只需在 `required_plugins` 中声明它（见下方模板），再运行 `packer init` 即可自动安装，无需手动下载。

本指南遵循该插件仓库中的 [Windows `kubevirt-iso` 示例](https://github.com/hashicorp/packer-plugin-kubevirt/tree/main/examples/builder/kubevirt-iso/windows)。

## Packer 模板

最小化的 `windows.pkr.hcl` 包含三部分：插件依赖声明、描述虚拟机及 Packer 连接方式（WinRM）的 `source` 块，以及列出各置备器（provisioner）的 `build` 块。

```hcl
packer {
  required_plugins {
    kubevirt = {
      # Published plugin — `packer init` installs it automatically.
      source  = "github.com/hashicorp/kubevirt"
      version = ">= 0.9.0"
    }
  }
}

source "kubevirt-iso" "windows" {
  kube_config = var.kube_config
  name        = var.image_name
  namespace   = var.namespace

  iso_volume_name = "windows-2022-x86-64-iso"   # the DataVolume you applied above

  disk_size          = "32Gi"
  instance_type      = "u1.large"
  instance_type_kind = "virtualmachineclusterinstancetype"
  preference         = "windows.2k22.virtio"
  preference_kind    = "virtualmachineclusterpreference"
  os_type            = "windows"

  networks {
    name = "default"
    pod {}
  }

  # Files placed on the setup CD. Windows Setup auto-reads autounattend.xml;
  # the scripts run at first boot and enable WinRM so Packer can connect.
  media_files = [
    "./autounattend.xml",
    "./scripts/enable-winrm.ps1",
    "./scripts/set-network.ps1",
  ]

  boot_command              = ["<wait1>"]   # press a key to boot from the install CD
  boot_wait                 = "5s"
  installation_wait_timeout = "20m"

  communicator       = "winrm"
  winrm_host         = "127.0.0.1"
  winrm_local_port   = 5000
  winrm_remote_port  = 5985
  winrm_username     = "Administrator"
  winrm_password     = var.build_password    # must match autounattend.xml
  winrm_wait_timeout = "45m"
}

build {
  sources = ["source.kubevirt-iso.windows"]

  # Confirm the WinRM connection is up.
  provisioner "powershell" {
    inline = ["(Get-CimInstance Win32_OperatingSystem).Caption"]
  }

  # Your software + guest configuration — replace with what you need baked in.
  provisioner "powershell" { script = "./scripts/install-software.ps1" }
  provisioner "powershell" { script = "./scripts/configure-guest.ps1" }     # RDP, disable sleep, etc.
  provisioner "powershell" { script = "./scripts/configure-autologon.ps1" } # optional: logged-in desktop on boot

  # FINAL provisioner — keep it last. Reverts the build-time WinRM/RDP
  # relaxations and strips any baked autologon password, so nothing weakened
  # from the build ships in the golden.
  provisioner "powershell" { script = "./scripts/harden.ps1" }
}
```

在 `variables.pkr.hcl` 中声明变量：

```hcl
variable "kube_config" {
  type    = string
  default = "${env("KUBECONFIG")}"
}

variable "namespace" {
  type    = string
  default = "tenant-root"
}

variable "image_name" {
  type    = string
  default = "windows"
}

variable "build_password" {
  type      = string
  sensitive = true
  default   = "REPLACE_ME_BUILD_PW"   # throwaway; must match autounattend.xml
}
```

## 应答文件（`autounattend.xml`）

Windows 安装程序会从媒体光盘读取 `autounattend.xml` 并执行无人值守安装。对构建流程至关重要的有两点：

- 将 **Administrator 密码**设置为与 `var.build_password` 相同的值——Packer 的 WinRM 通信器依靠它进行认证。
- 在首次登录时运行 `enable-winrm.ps1`，开启 WinRM（基础认证 + 非加密，端口 5985）以便 Packer 连接。这些放宽的策略仅是**临时的**——在捕获黄金镜像之前，`harden.ps1` 会将它们全部恢复。

`autounattend.xml` 中的密码只是构建期占位符，并非真实密钥——请参阅下方警示。

## 执行构建

```bash
export KUBECONFIG=/path/to/kubeconfig
export PKR_VAR_build_password='<throwaway-build-password>'   # must match autounattend.xml
packer init .    # installs the KubeVirt builder plugin
packer build .
```

Packer 会从 ISO 引导虚拟机、等待 WinRM 就绪、按顺序运行各个置备器，然后关闭虚拟机。如果你的某个安装程序**不支持静默安装**（无法脚本化），请改为交互式安装：通过 RDP 连接到运行中的虚拟机（自动登录会直接进入桌面），通过图形界面完成安装与验证，随后注销并让构建继续执行至 `harden.ps1`。构建完成后，即可将虚拟机磁盘捕获为黄金镜像。

{{% alert title="切勿在镜像中固化凭据或密钥" color="warning" %}}

`autounattend.xml` 和 `variables.pkr.hcl` 中的构建期 Administrator/WinRM 密码只是一次性占位符——每次构建都应更换，并在部署时重置。切勿将自动登录密码固化进镜像：请在部署时动态注入，或使用 Sysinternals `Autologon.exe`（它会将其存储为加密的 LSA 机密）。任何应用凭据都应在运行中的虚拟机内手动输入，绝不能提交到镜像或 Git 仓库中。

{{% /alert %}}

{{% alert title="在评估版介质上运行 Sysprep" color="warning" %}}

在 Windows Server 评估版 ISO 上，`sysprep /generalize` 可能会发生崩溃（`spopk.dll`）。如果遇到此情况，可以在**不执行** generalize 的情况下捕获黄金镜像——但这样克隆出的虚拟机将共享相同的 SID 和计算机名，仅适合单台虚拟机场景；如果运行多台，请为每个克隆分配唯一名称。生产环境必须使用已购买许可的非评估版介质。

{{% /alert %}}

## 在 Cozystack 中注册镜像

获得捕获后的 Windows 磁盘后，可通过以下两种方式之一使其可复用：

- **作为按虚拟机克隆的命名镜像（推荐用于自定义磁盘）。** 将准备好的磁盘捕获为 `cozy-public` 命名空间中的 `vm-default-images-<name>` DataVolume，再通过 `source.image.name` 从中创建各个 `VMDisk`——完整流程请参阅 [可克隆虚拟机](/docs/v1.7/virtualization/cloneable-vms/)。对于磁盘并非单一公开 URL 的自定义 Windows 镜像，这是正确方案。克隆策略（存储智能克隆 vs 宿主机辅助拷贝）由 CDI 和存储后端共同决定，并非在清单中硬性设定；在某些存储后端上，智能克隆可能会报告 `Succeeded` 但目标卷实际为空，因此依赖前请务必验证克隆出的 DataVolume 既达到 `Succeeded` 状态又确实包含数据。如果目标卷为空，请在 `vm-default-images-<name>` DataVolume 上添加注解 `cdi.kubevirt.io/cloneType: copy`，强制执行宿主机辅助的逐字节拷贝——它要么完整填充目标卷，要么明确报错，而不会静默成功。
- **作为 `vm-default-images` 集合条目。** 该方式用于从公开 HTTP(S) URL 缓存镜像——请参阅 [黄金镜像](/docs/v1.7/virtualization/vm-image/)。它适用于可通过 URL 获取的*原生*基础镜像，而不适用于自定义捕获的磁盘。

## 创建并访问虚拟机

使用克隆出的 Windows 磁盘创建 `VMInstance`，并显式指定 Windows 偏好配置和实例类型（否则虚拟机将默认使用 `ubuntu` 配置文件，以错误的设备和调度参数引导 Windows）：

```bash
kubectl -n tenant-root create -f- <<EOF
apiVersion: apps.cozystack.io/v1alpha1
kind: VMInstance
metadata:
  name: windows
spec:
  instanceProfile: windows.2k22.virtio
  instanceType: u1.large
  disks:
  - name: windows
EOF
```

通过 VNC 或 RDP 端口转发访问桌面：

```bash
virtctl vnc vm-instance-windows -n tenant-root
# or forward RDP (3389) and connect with an RDP client
```

自动登录会直接带你进入就绪的桌面环境。

{{% alert title="停止虚拟机" color="info" %}}

请使用 `virtctl stop --force` 停止以这种方式构建的 Windows 虚拟机——优雅 ACPI 关机在这种镜像上并不总是可靠。

{{% /alert %}}
