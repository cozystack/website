---
title: 在 Cozystack 中运行 MikroTik RouterOS
linkTitle: MikroTik RouterOS
description: 在 Cozystack 上将 MikroTik RouterOS（CHR）部署为虚拟网络设备
weight: 60
aliases:
- /docs/v1.7/operations/virtualization/mikrotik
- /docs/v1.7/networking/mikrotik
source_digest: sha256:69e0bada63651f2d24d909e5275d626fc2142d96953f2cec18c0eeab376b1e24
l10n: mt
translation_review: auto-reviewed
---

## 前置条件

-   MikroTik RouterOS ISO 镜像（CHR 或 NPK 安装镜像），例如 `mikrotik-7.19.3.iso`。
-   所连租户网络中可用的静态 IP 或 DHCP 服务。
-   已在本地环境安装 [KubeVirt 客户端 `virtctl`](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/)，
    并配置好指向你的租户命名空间。
-   Cozystack v0.34.2 或更高版本。

## 安装步骤

### 1. 准备磁盘

需要准备**两块磁盘**：

1.  **安装 ISO** —— 光盘模式（optical）。
2.  **系统磁盘** —— 非光盘模式（non-optical）。

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: mikrotik-iso
spec:
  source:
    http:
      url: https://download.mikrotik.com/routeros/7.19.3/mikrotik-7.19.3.iso
  optical: true
  storage: 1Gi
  storageClass: replicated
---
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: mikrotik-system
spec:
  optical: false
  storage: 1Gi
  storageClass: replicated
```

### 2. 创建 VMInstance

RouterOS 不需要专用的实例配置文件（instance profile）。
使用轻量级 Linux 配置文件（如 `ubuntu`）并搭配小型实例类型（如 `u1.medium`）即可：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMInstance
metadata:
  name: mikrotik-demo
spec:
  running: true
  instanceType: "u1.medium"
  instanceProfile: ubuntu
  disks:
    - name: mikrotik-system
      bus: sata
    - name: mikrotik-iso
      bus: sata
```

### 3. 安装 RouterOS

1.  打开控制台：
    
    ```bash
    virtctl vnc mikrotik-demo -n tenant-test
    ```
    
2.  当提示选择安装包时，勾选所需的组件包（通常为 *system*、*routing*、*security*），
    并确认格式化系统磁盘。
    
3.  安装完成后，移除安装 ISO 磁盘。

### 4. 调整 MTU（可选）

Cozystack 的虚拟网络接口默认采用 **MTU 1400**。
RouterOS 在 Virtio-Net 网卡上会自动适配该值，但你也可以手动检查或修改：

```bash
/interface ethernet print detail
/interface ethernet set [find default-name~"ether1"] mtu=1400
```

请避免使用老旧的 `e1000/vmxnet` 驱动，因为它们会忽略非 1500 的 MTU 设置，可能导致大数据包被丢弃。
