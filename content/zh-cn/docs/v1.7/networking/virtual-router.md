---
title: 虚拟路由器
linkTitle: 虚拟路由器
description: 在虚拟机中部署虚拟路由器
weight: 40
aliases:
- /docs/v1.7/operations/virtualization/virtual-router
source_digest: sha256:d70aacc6533c6f149553fe80e366ec7988c469db31a4e3af2d31582591c93168
l10n: mt
translation_review: auto-reviewed
---

自 [v0.27.0](https://github.com/cozystack/cozystack/releases/tag/v0.27.0) 版本起，Cozystack 支持部署虚拟路由器（亦称“路由设备”或“中间盒设备”）。
该功能允许基于虚拟机实例创建虚拟路由器，用于在不同网络之间路由流量。

## 创建虚拟路由器

创建虚拟路由器需要 Cozystack 管理员账号。

1.  **创建虚拟机实例**<br/>
    使用标准的 `vm-instance` 和 `virtual-machine` 包创建虚拟机实例。

1.  **禁用防 IP 欺骗保护**<br/>
    要作为虚拟路由器运行，需要禁用该虚拟机实例的防 IP 欺骗保护：

    ```bash
    kubectl patch virtualmachines.kubevirt.io virtual-machine-example --type=merge \
        -p '{"spec":{"template":{"metadata":{"annotations":{"ovn.kubernetes.io/port_security": "false"}}}}}'
    ```

1.  **重启虚拟机**

    ```bash
    virtctl stop virtual-machine-example
    virtctl start virtual-machine-example
    ```

1.  **获取虚拟机的 IP 地址**

    ```bash
    kubectl get vmi
    ```

    输出中将包含新虚拟机的 IP 地址：

    ```console
    NAME                      AGE     PHASE     IP            NODENAME        READY
    virtual-machine-example   3d4h    Running   10.244.8.56   gld-csxhk-003   True
    ```

1.  **为 Tenant 配置自定义路由**<br/>
    编辑租户命名空间：

    ```bash
    kubectl edit namespace tenant-example
    ```

    添加以下注解，将前面查到的路由器 IP 填作 `gw`，将交由路由器处理的子网掩码填作 `dst`：

    ```yaml
    ovn.kubernetes.io/routes: |
      [{
        "gw": "10.244.8.56",
        "dst": "10.10.13.0/24"
      }]
    ```

此后，这些自定义路由将应用到该租户命名空间内的所有 Pod。
