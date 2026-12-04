---
title: 可克隆虚拟机
linkTitle: 可克隆虚拟机
description: 创建可克隆的虚拟机
weight: 40
source_digest: sha256:18ec0e77ec574aae89db1f326abdd6378f0051ffedad3c267fa6ee07aff03712
l10n: mt
translation_review: auto-reviewed
---

要创建可克隆的虚拟机，需要先创建一个 `VMDisk` 和一个 `VMInstance`。本指南以 `ubuntu` 基础镜像为例进行说明。

1. **创建 VMDisk**

   ```yaml
   apiVersion: apps.cozystack.io/v1alpha1
   kind: VMDisk
   metadata:
     name: ubuntu-source
     namespace: tenant-root
   spec:
     optical: false
     source:
       http:
         url: https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
     storage: 20Gi
     storageClass: replicated
   ```

   {{% alert color="info" %}}
   由于后续扩展磁盘较为复杂，建议在创建时预留额外空间以满足未来的增长需求。
   {{% /alert %}}

2. **创建 VMInstance**

   由于 `VirtualMachine` 自定义资源不便于管理多块磁盘，这里改用 `VMInstance`。

   使用以下模板创建 `VMInstance`：

   ```yaml
   apiVersion: apps.cozystack.io/v1alpha1
   kind: VMInstance
   metadata:
     name: sourcevm
     namespace: tenant-root
   spec:
     externalMethod: PortList
     disks:
       - name: ubuntu-source
     externalPorts:
       - 22
     instanceProfile: ubuntu
     instanceType: ""
     running: true
     sshKeys:
       - <paste your ssh public key here>
     external: true
     resources:
       cpu: "2"
       memory: 4Gi
   ```

   虚拟机创建后会获得一个负载均衡器外部 IP 地址。可通过以下命令查看：

   ```bash
   kubectl get svc -n tenant-root vm-instance-sourcevm
   ```

3. **通过 SSH 登录虚拟机**

   现在可以使用该外部 IP 地址通过 SSH 登录虚拟机。`ubuntu` 基础镜像的默认用户为 `ubuntu`：
   ```bash
   ssh ubuntu@<external IP>
   ```

   在克隆之前，先按需配置好该虚拟机。

4. **删除 VMInstance**

   磁盘上的数据会被保留：
   ```bash
   kubectl delete vminstance -n tenant-root sourcevm
   ```

5. **创建磁盘镜像**
   ```yaml
   apiVersion: cdi.kubevirt.io/v1beta1
   kind: DataVolume
   metadata:
     name: "vm-image-sourcevm" # prefix vm-image is necessary
     namespace: cozy-public # do not change
     annotations:
       cdi.kubevirt.io/storage.bind.immediate.requested: "true"
   spec:
     source:
       pvc:
         name: vm-disk-ubuntu-source
         namespace: tenant-root
     storage:
       resources:
         requests:
           storage: 20Gi
       storageClassName: replicated
   ```

   镜像创建需要一定时间，请等待完成后再继续。
   你可以使用以下命令查看进度：
   ```bash
   kubectl get datavolume -n cozy-public vm-image-sourcevm
   ```
   就绪后的示例输出：

   ```text
   NAME                PHASE       PROGRESS   RESTARTS   AGE
   vm-image-sourcevm   Succeeded   100.0%                7m32s
   ```

6. **基于克隆镜像创建 VMDisk**
   ```yaml
   apiVersion: apps.cozystack.io/v1alpha1
   kind: VMDisk
   metadata:
     name: ubuntu-cloned-1
     namespace: tenant-root
   spec:
     optical: false
     source:
       image:
         name: sourcevm # image name without prefix
     storage: 20Gi # size greater or equal to the disk image size
     storageClass: replicated
   ```

7. **基于克隆磁盘创建 VMInstance**
   ```yaml
   apiVersion: apps.cozystack.io/v1alpha1
   kind: VMInstance
   metadata:
     name: cloned-vm
     namespace: tenant-root
   spec:
     external: true
     externalMethod: PortList
     cloudInit: "hostname: my-cloned-vm"
     cloudInitSeed: "1"
     disks:
       - name: ubuntu-cloned-1
     externalPorts:
       - 22
     instanceProfile: ubuntu
     running: true
   ```

   为确保克隆后的虚拟机网络正常工作，你必须通过 `.spec.cloudInit` 覆盖其 `hostname`，并提供唯一的 `.spec.cloudInitSeed`，以避免与源虚拟机发生冲突。
