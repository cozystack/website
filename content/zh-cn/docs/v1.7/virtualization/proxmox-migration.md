---
title: 从 Proxmox 迁移虚拟机
linkTitle: 从 Proxmox 迁移
description: 将虚拟机从 Proxmox VE 迁移至 Cozystack 的分步指南
weight: 65
source_digest: sha256:61908cee5ca11203271e642058891ebb2efb55bea82228fb98892bff3227a10b
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何通过导出虚拟机磁盘镜像并上传至目标环境的方式，将虚拟机从 Proxmox VE 迁移到 Cozystack。

{{< note >}}
迁移通过将虚拟机磁盘导出为文件再上传至 Cozystack 来完成。
迁移过程中不会保留虚拟机运行状态和快照。
{{< /note >}}

## 前置条件

开始迁移之前，请确保已准备好以下环境：

1. 本地机器已安装 **KubeVirt 客户端 `virtctl`**：
   - 安装指南：[KubeVirt 用户指南 —— Virtctl 客户端工具](https://kubevirt.io/user-guide/user_workloads/virtctl_client_tool/)

2. 已在 Cozystack 集群中**配置上传代理（upload proxy）访问**：
   - 修补平台 Package，暴露 `cdi-uploadproxy`：

     ```bash
     kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
       -p '[{"op": "add", "path": "/spec/components/platform/values/publishing/exposedServices/-", "value": "cdi-uploadproxy"}]'
     ```

   - 修补 `kubevirt-cdi` Package，配置 CDI 上传代理端点：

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

3. 已配置访问上传代理所需的 **DNS 或 hosts 文件**：
   - 如有需要，在本地机器的 `/etc/hosts` 中添加解析记录：
     ```
     <UPLOAD_PROXY_IP> cdi-uploadproxy.example.org
     ```

## 步骤 1：从 Proxmox 导出虚拟机磁盘

导出之前，请确保待迁移的虚拟机已在 Proxmox 中关机。

将虚拟机磁盘导出为 qcow2 格式（或其他受 KubeVirt 支持的格式）的文件：

```bash
# Example: Export VM disk from Proxmox storage
qm disk export <vmid> <disk> /tmp/vm-disk.qcow2
```

执行后将得到可供上传的磁盘镜像文件（例如 `vm-disk.qcow2`）。

{{< note >}}
导出磁盘的具体命令可能因 Proxmox 的存储后端及配置而异。
详情请参阅 [Proxmox VE 文档](https://pve.proxmox.com/wiki/Qm_status)。
{{< /note >}}

## 步骤 2：创建用于上传的 VMDisk

在 Cozystack 中创建一个使用 `source.upload` 的 `VMDisk` 资源，为镜像上传做好准备：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: proxmox-vm-disk
  namespace: tenant-root
spec:
  source:
    upload: {}
  storage: 10Gi
  storageClass: replicated
```

应用清单：

```bash
kubectl apply -f vmdisk-upload.yaml
```

观察磁盘创建状态：

```bash
kubectl get vmdisk -n tenant-root
kubectl describe vmdisk proxmox-vm-disk -n tenant-root
```

## 步骤 3：上传磁盘镜像

VMDisk 创建完成并准备就绪后，使用 `virtctl` 上传磁盘镜像：

```bash
virtctl image-upload dv vm-disk-proxmox-vm-disk \
  -n tenant-root \
  --image-path=./vm-disk.qcow2 \
  --uploadproxy-url https://cdi-uploadproxy.example.org \
  --insecure
```

{{< note >}}
DataVolume 的命名规则为 `vm-disk-<vmdisk-name>`。
如果 VMDisk 的名称为 `proxmox-vm-disk`，对应的 DataVolume 名称即为 `vm-disk-proxmox-vm-disk`。
{{< /note >}}

等待上传完成。你可以使用以下命令监控进度：

```bash
kubectl get dv -n tenant-root
kubectl describe dv vm-disk-proxmox-vm-disk -n tenant-root
```

当状态显示为 `Succeeded` 时，表示上传已完成。

## 步骤 4：创建 VMInstance

磁盘上传完成后，创建 VMInstance 并从已上传的磁盘启动：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: VMInstance
metadata:
  name: migrated-vm
  namespace: tenant-root
spec:
  running: true
  instanceType: u1.medium
  disks:
    - name: proxmox-vm-disk
  # Optional: configure network, cloud-init, etc.
```

应用清单：

```bash
kubectl apply -f vminstance.yaml
```

验证虚拟机是否正在运行：

```bash
kubectl get vm -n tenant-root
kubectl get vmi -n tenant-root
```

## 步骤 5：访问迁移后的虚拟机

使用 `virtctl` 访问虚拟机控制台：

```bash
# Serial console
virtctl console vm-instance-migrated-vm -n tenant-root

# VNC access
virtctl vnc vm-instance-migrated-vm -n tenant-root

# SSH (if configured)
virtctl ssh user@vm-instance-migrated-vm -n tenant-root
```

## 迁移检查清单

可使用以下检查清单跟踪迁移进度：

- [ ] 从 Proxmox 导出虚拟机磁盘（qcow2 或其他兼容格式）
- [ ] 在本地机器安装 `virtctl`
- [ ] 在 Cozystack 中配置上传代理访问
- [ ] 为上传代理添加 DNS 或 hosts 解析记录（如有需要）
- [ ] 在 Cozystack 中创建带有 `source.upload` 的 VMDisk
- [ ] 使用 `virtctl image-upload` 上传磁盘镜像
- [ ] 等待上传完成（状态变为 `Succeeded`）
- [ ] 使用已上传的磁盘创建 VMInstance
- [ ] 验证虚拟机正常启动
- [ ] 测试虚拟机网络连通性与各项功能

## 故障排查

### 上传因连接错误失败

**现象：** `virtctl image-upload` 报连接被拒绝或超时。

**解决方法：**
- 验证上传代理是否可达：`curl -k https://cdi-uploadproxy.example.org`
- 检查 `/etc/hosts` 记录是否与上传代理 IP 一致
- 确保平台 Package 的 `publishing.exposedServices` 中包含 `cdi-uploadproxy`

### 上传进度停留在 0%

**现象：** 上传已启动但进度一直没有推进。

**解决方法：**
- 检查 DataVolume 状态：`kubectl describe dv vm-disk-<name> -n tenant-root`
- 确认存储类有足够的可用容量
- 查看 CDI Pod 日志：`kubectl logs -n cozy-system -l app=cdi-uploadproxy`

### 迁移后虚拟机无法启动

**现象：** 虚拟机开始引导但无法正常启动。

**解决方法：**
- 检查在 VMInstance 规格中是否将该磁盘挂载为第一块磁盘
- 确认磁盘格式受支持（qcow2、raw）
- 查看虚拟机启动日志：`virtctl console vm-instance-<name> -n tenant-root`
- 确保虚拟机内驱动与 KubeVirt 兼容（推荐使用 VirtIO）

## 后续步骤

迁移完成后，你可以进一步：

- 配置 [cloud-init](/docs/v1.7/virtualization/vm-instance/) 以实现虚拟机自动化初始化
- 查阅[实例类型与配置文件](/docs/v1.7/virtualization/resources/)以优化资源分配
- 考虑创建[黄金镜像](/docs/v1.7/virtualization/vm-image/)用于后续虚拟机部署
