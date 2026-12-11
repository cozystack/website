---
title: Cozystack 中的虚拟化功能
linkTitle: 虚拟化
description: 在 Cozystack 中部署、配置和使用虚拟机的完整指南。
weight: 50
aliases:
- /docs/v1.7/operations/virtualization
- /docs/v1.7/operations/virtualization/virtual-machines
source_digest: sha256:6cafd8bd0cca8c8889fca0ce6a0481e3aa7f78dd92043ee5c06abecfe7d09fd4
l10n: mt
translation_review: auto-reviewed
---

本指南介绍虚拟化功能在 Cozystack 中的工作原理。

## 虚拟化组件包

Cozystack 应用目录包含两个与虚拟化相关的组件包：

- `vm-disk` —— 虚拟机磁盘
- `vm-instance` —— 虚拟机实例

### 虚拟机磁盘

在创建虚拟机实例之前，需要先创建用于启动虚拟机的磁盘。

该组件包用于定义存储数据的虚拟机磁盘。
你可以使用预先准备好的镜像（也称为黄金镜像）、通过 HTTP 将镜像下载到磁盘，或从本地镜像上传。
你也可以创建空磁盘。

1. **黄金镜像**：

   ```yaml
   ## @param source The source image location used to create a disk
   source:
     image:
       name: ubuntu
   ```
    

1. **HTTP**：

   ```yaml
   source:
     http:
       url: "https://download.cirros-cloud.net/0.6.2/cirros-0.6.2-x86_64-disk.img"
   ```

3. **上传**：

   ```yaml
   source:
     upload: {}
   ```
   磁盘创建完成后，系统会生成一条用于通过 `virtctl` 工具上传镜像的命令。

   {{< note >}}
   要让 `virtctl` 知晓用于上传镜像的正确端点，需要在集群中配置该端点：

   1. 修补平台 Package，将 `cdi-uploadproxy` 与控制台一同对外暴露：

      ```bash
      kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
        -p '[{"op": "add", "path": "/spec/components/platform/values/publishing/exposedServices/-", "value": "cdi-uploadproxy"}]'
      ```

   <!-- TODO: automate this -->
   2. 修补 `kubevirt-cdi` Package，提供有效的 CDI uploadproxy 端点：

      ```bash
      kubectl patch packages.cozystack.io cozystack.kubevirt-cdi --type=merge -p '{
        "spec": {
          "components": {
            "kubevirt-cdi": {
              "values": {
                "uploadProxyURL": "https://cdi-uploadproxy.example.org"
              }
            }
          }
        }
      }'
      ```

   {{< /note >}}

4. **空磁盘**：

   ```yaml
   source: {}
   ```


你还可以选择将磁盘指定为光驱（CD-ROM）：

```yaml
optical: true
```

创建好的磁盘可以挂载到虚拟机实例上。

参见应用参考文档：[`vm-disk`](/docs/v1.7/virtualization/vm-disk/)。

### 虚拟机实例

该组件包用于定义虚拟机实例，需要指定此前创建的 `vm-disk`。
第一块磁盘始终为可启动磁盘，虚拟机将尝试从该磁盘引导启动。

```yaml
disks:
- name: example-system
- name: example-data
```

其余参数与简易虚拟机（Virtual Machine）类似。

参见应用参考文档：[`vm-instance`](/docs/v1.7/virtualization/vm-instance/)。

## 访问虚拟机

你可以使用 `virtctl` 工具访问虚拟机：
- [KubeVirt 用户指南 —— Virtctl 客户端工具](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/)

访问串口控制台：

```
virtctl console <vm>
```

通过 VNC 访问虚拟机：

```
virtctl vnc <vm>
```

通过 SSH 登录虚拟机：

```
virtctl ssh <user>@<vm>
```
