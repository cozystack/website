---
title: 创建与使用命名虚拟机镜像
linkTitle: 黄金镜像
description: 在 Cozystack 中创建、管理与使用黄金（命名）虚拟机镜像以加快虚拟机部署的指南。
weight: 35
source_digest: sha256:e5fdf8f91b7cfa7a6238a150a2ada5ab039934679dca934b5f4a9f64d293058f
l10n: mt
translation_review: auto-reviewed
---

<!--
https://app.read.ai/analytics/meetings/01K0BTTJ1VMJHJ6A5FVV81A3PD
-->

Cozystack 中的黄金镜像允许管理员预先准备**命名操作系统镜像**，供用户后续在创建虚拟机时复用。  
本指南介绍黄金镜像的优势、创建方法以及在部署虚拟机时的使用方式。

默认情况下，每当用户创建虚拟机时，Cozystack 都会从源 URL 下载所需镜像。  
在短时间内连续创建多台虚拟机时，这可能会成为性能瓶颈。  
黄金镜像通过将镜像缓存在本地来解决此问题，避免重复下载并显著加快部署速度。

## 命名规范（重要）

Cozystack 会自动为内部 Kubernetes 资源添加前缀：

| 用户可见名称 | 资源类型 | 实际资源名称 |
|-------------------|---------------|----------------------|
| `<image>` | `cozy-public` 中的 DataVolume（黄金镜像） | `vm-default-images-<image>` |
| `<disk>` | 由 VMDisk 创建的 DataVolume | `vm-disk-<disk>` |
| `<vm>` | 由 VMInstance 创建的 VirtualMachine | `vm-instance-<vm>` |

这意味着如果你创建一个名为 `ubuntu` 的 VMInstance，Kubernetes 中的 VirtualMachine 资源名称将为 `vm-instance-ubuntu`。

## 默认镜像集合（可选软件包）

Cozystack 提供可选软件包 `vm-default-images`，可在 `cozy-public` 命名空间中置备一组精选的预构建黄金镜像（Ubuntu、Rocky Linux、AlmaLinux、Debian、CentOS Stream、openSUSE、Alpine）。**该软件包默认处于禁用状态，必须显式启用。**

{{% alert title="存储要求" color="warning" %}}
默认镜像集合大约需要申请 **320Gi** 存储空间（16 个镜像 × 每个 20Gi）。启用前请根据集群容量精简镜像列表或调小单个镜像的存储大小。
{{% /alert %}}

默认集合包含以下镜像：

| 镜像名称 | 说明 |
|---|---|
| `ubuntu-20.04` | Ubuntu 20.04 LTS (Focal Fossa) |
| `ubuntu-22.04` | Ubuntu 22.04 LTS (Jammy Jellyfish) |
| `ubuntu-24.04` | Ubuntu 24.04 LTS (Noble Numbat) |
| `debian-12` | Debian 12 (Bookworm) |
| `debian-13` | Debian 13 (Trixie) |
| `rocky-8` | Rocky Linux 8 |
| `rocky-9` | Rocky Linux 9 |
| `rocky-10` | Rocky Linux 10 |
| `almalinux-8` | AlmaLinux 8 |
| `almalinux-9` | AlmaLinux 9 |
| `almalinux-10` | AlmaLinux 10 |
| `centos-stream-9` | CentOS Stream 9 |
| `centos-stream-10` | CentOS Stream 10 |
| `opensuse-leap-15.6` | openSUSE Leap 15.6 |
| `opensuse-leap-16.0` | openSUSE Leap 16.0 |
| `alpine-3.21` | Alpine Linux 3.21 |

可以使用以下命令列出所有可用镜像：
```bash
kubectl -n cozy-public get dv -l app.kubernetes.io/managed-by=cozystack
```

### 启用软件包

在 [平台 Package](/docs/v1.7/operations/configuration/platform-package/) 的 `bundles.enabledPackages` 中添加 `cozystack.vm-default-images`：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/bundles/enabledPackages/-", "value": "cozystack.vm-default-images"}]'
```

等待一分钟让平台 chart 完成调谐，然后验证 HelmRelease 和 DataVolume：

```bash
kubectl get helmrelease -n cozy-system vm-default-images
kubectl -n cozy-public get dv
```

该软件包置备的 DataVolume 命名为 `vm-default-images-<image>`，并作为名为 `<image>`（例如 `ubuntu-24.04`、`debian-12`）的黄金镜像暴露给租户。

### 配置镜像列表

通过编辑 `cozystack.vm-default-images` Package 并在 `spec.components.vm-default-images.values` 下设置配置值来覆盖默认列表。其 schema 定义在 chart 的 [values.yaml](https://github.com/cozystack/cozystack/blob/{{< version-pin "cozystack_tag" >}}/packages/system/vm-default-images/values.yaml) 中：

- `storageClass`——所有镜像的默认 StorageClass；留空时回退至集群默认存储类。
- `images[]`——黄金镜像条目列表。每条记录包含：
  - `name`——暴露给用户的镜像名称（例如 `ubuntu-24.04`）。
  - `url`——镜像源的 HTTP(S) URL。
  - `storage`——分配的存储大小（例如 `20Gi`）。
  - `storageClass`——单个镜像对全局 StorageClass 的覆盖项。
  - `os.family`、`os.name`、`os.version`、`architecture`、`description`——在 UI 中展示的可选元数据。

示例：将默认列表精简为两个镜像并固定 StorageClass：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.vm-default-images
spec:
  variant: default
  components:
    vm-default-images:
      values:
        storageClass: replicated
        images:
          - name: ubuntu-24.04
            url: https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
            storage: 20Gi
            os:
              family: Linux
              name: Ubuntu
              version: "24.04"
            architecture: amd64
            description: "Ubuntu 24.04 LTS (Noble Numbat) cloud image"
          - name: debian-12
            url: https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2
            storage: 20Gi
            os:
              family: Linux
              name: Debian
              version: "12"
            architecture: amd64
            description: "Debian 12 (Bookworm) generic cloud image"
```

在安装该软件包后如需移除某个镜像，请将其从 `images[]` 中删去，并删除遗留的孤儿 DataVolume：

```bash
kubectl -n cozy-public delete dv vm-default-images-<name>
```

## 添加自定义黄金镜像

创建额外的命名虚拟机镜像需要 Cozystack 管理员账号。

添加自定义镜像最简单的方式是使用 CLI 脚本。  
可以从 Cozystack {{< version-pin "cozystack_tag" >}} 发布标签下载 [`cdi_golden_image_create.sh`](https://github.com/cozystack/cozystack/blob/{{< version-pin "cozystack_tag" >}}/hack/cdi_golden_image_create.sh) 脚本：

```bash
wget https://raw.githubusercontent.com/cozystack/cozystack/{{< version-pin "cozystack_tag" >}}/hack/cdi_golden_image_create.sh
chmod +x cdi_golden_image_create.sh
```

该脚本会使用你当前的 `kubectl` 配置。  
运行前请确保配置指向目标 Cozystack 集群。

运行脚本并传入镜像名称及其 URL，即可添加自定义镜像：

```bash
cdi_golden_image_create.sh '<name>' 'https://<image-url>'
```

例如，添加一个 Talos 镜像：

```bash
cdi_golden_image_create.sh 'talos' 'https://github.com/siderolabs/talos/releases/download/v1.7.6/nocloud-amd64.raw.xz'
```

在底层，该脚本会在 `cozy-public` 命名空间中创建一个 `kind: DataVolume` 的 Kubernetes 资源。  
资源名称由前缀 `vm-default-images-` 与镜像名拼接而成。  
例如，资源 `vm-default-images-talos` 会创建一个可通过名称 `talos` 访问的镜像。

可通过以下命令跟踪导入进度：
```bash
kubectl -n cozy-public get dv
kubectl -n cozy-public describe dv vm-default-images-talos
```

## 使用黄金镜像

### 从黄金镜像创建 VMDisk

要将黄金镜像作为虚拟机磁盘的来源，请创建一个通过 `source.image.name` 引用该镜像名称的 VMDisk：

```bash
kubectl -n tenant-root create -f- <<EOF
apiVersion: apps.cozystack.io/v1alpha1
kind: VMDisk
metadata:
  name: ubuntu
spec:
  source:
    image:
      name: ubuntu-24.04
  storage: 20Gi
EOF
```

可使用以下命令监控创建进度：
```bash
kubectl -n tenant-root get vmdisk
kubectl -n tenant-root get dv
kubectl -n tenant-root describe dv vm-disk-ubuntu
```

### 将磁盘挂载到虚拟机

接下来，创建一个使用该磁盘的 VMInstance：
```bash
kubectl -n tenant-root create -f- <<EOF
apiVersion: apps.cozystack.io/v1alpha1
kind: VMInstance
metadata:
  name: ubuntu
spec:
  disks:
  - name: ubuntu
EOF
```

使用以下命令查看 VirtualMachine 状态：
```bash
kubectl get vm -n tenant-root
```

要连接到该虚拟机，请运行：
```bash
virtctl console vm-instance-ubuntu -n tenant-root
```
