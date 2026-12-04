---
title: 虚拟机资源规格
linkTitle: 资源参考
description: 虚拟机实例类型（Instance Type）与实例配置文件（Instance Profile）参考
weight: 100
aliases:
- /docs/v1.7/operations/virtualization/resources
source_digest: sha256:ccaa60749efbcaeea0a6edc8494ccc8722b000891b7899dc7ecc8ccd0f95afc1
l10n: mt
translation_review: auto-reviewed
---

每台虚拟机都包含以下两项配置：

- `instanceType` 定义分配给虚拟机的计算资源规格。
- `instanceProfile` 定义与所运行操作系统相匹配的一组虚拟机偏好设置。

## 实例类型资源（Instance Type）

### 参考表

Cozystack 提供以下实例类型（instancetype）资源：

名称 | vCPU | 内存
-----|-------|-------
cx1.2xlarge  |  8  |  16Gi
cx1.4xlarge  |  16  |  32Gi
cx1.8xlarge  |  32  |  64Gi
cx1.large  |  2  |  4Gi
cx1.medium  |  1  |  2Gi
cx1.xlarge  |  4  |  8Gi
gn1.2xlarge  |  8  |  32Gi
gn1.4xlarge  |  16  |  64Gi
gn1.8xlarge  |  32  |  128Gi
gn1.xlarge  |  4  |  16Gi
m1.2xlarge  |  8  |  64Gi
m1.4xlarge  |  16  |  128Gi
m1.8xlarge  |  32  |  256Gi
m1.large  |  2  |  16Gi
m1.xlarge  |  4  |  32Gi
n1.2xlarge  |  16  |  32Gi
n1.4xlarge  |  32  |  64Gi
n1.8xlarge  |  64  |  128Gi
n1.large  |  4  |  8Gi
n1.medium  |  4  |  4Gi
n1.xlarge  |  8  |  16Gi
o1.2xlarge  |  8  |  32Gi
o1.4xlarge  |  16  |  64Gi
o1.8xlarge  |  32  |  128Gi
o1.large  |  2  |  8Gi
o1.medium  |  1  |  4Gi
o1.micro  |  1  |  1Gi
o1.nano  |  1  |  512Mi
o1.small  |  1  |  2Gi
o1.xlarge  |  4  |  16Gi
rt1.2xlarge  |  8  |  32Gi
rt1.4xlarge  |  16  |  64Gi
rt1.8xlarge  |  32  |  128Gi
rt1.large  |  2  |  8Gi
rt1.medium  |  1  |  4Gi
rt1.micro  |  1  |  1Gi
rt1.small  |  1  |  2Gi
rt1.xlarge  |  4  |  16Gi
u1.2xlarge  |  8  |  32Gi
u1.2xmedium  |  2  |  4Gi
u1.4xlarge  |  16  |  64Gi
u1.8xlarge  |  32  |  128Gi
u1.large  |  2  |  8Gi
u1.medium  |  1  |  4Gi
u1.micro  |  1  |  1Gi
u1.nano  |  1  |  512Mi
u1.small  |  1  |  2Gi
u1.xlarge  |  4  |  16Gi


### U 系列

U 系列定位均衡，适合通用型应用。

*U* 是“Universal（通用）”的缩写，体现其面向各类通用工作负载的设计理念。

该系列实例类型的虚拟机将与其他虚拟机按时间片共享物理 CPU 核心。

本系列的主要特性包括：
- *可突发 CPU 性能* —— 工作负载具备基准计算性能，并在存在富余计算资源时允许突发至基准之上。
- *vCPU 与内存配比（1:4）* —— 1:4 的 vCPU 与内存比例，有助于降低单节点上的资源争用干扰。

### O 系列

O 系列基于 U 系列构建，唯一区别在于启用了内存超售（overcommit）。

*O* 是“Overcommitted（超售）”的缩写。

本系列的主要特性包括：
- *可突发 CPU 性能* —— 工作负载具备基准计算性能，并在存在富余计算资源时允许突发至基准之上。
- *超售内存* —— 通过内存超售提高单节点的工作负载密度。
- *vCPU 与内存配比（1:4）* —— 1:4 的 vCPU 与内存比例，有助于降低单节点上的资源争用干扰。

### CX 系列

CX 系列为计算密集型应用提供独占计算资源。

*CX* 是“Compute Exclusive（计算独占）”的缩写。

独占计算资源会直接分配给虚拟机的计算线程。为此，系统还会（根据磁盘和网卡数量）额外申请若干核心，将 I/O 线程从专用于工作负载的核心上卸载出去。
此外，该系列还会将所使用核心的 NUMA 拓扑透传给虚拟机。

本系列的主要特性包括：
- *大页内存（Hugepages）* —— 使用大页内存以提升内存访问性能。
- *独占 CPU* —— 为每个 vCPU 独占分配物理核心，为工作负载提供稳定、高性能的计算保障。
- *隔离的模拟器线程* —— 将 Hypervisor 模拟器线程与 vCPU 隔离，降低模拟开销对工作负载的影响。
- *vNUMA* —— 将物理 NUMA 拓扑映射至客户机，以优化客户机侧缓存利用率。
- *vCPU 与内存配比（1:2）* —— 1:2 的 vCPU 与内存比例。

### M 系列

M 系列为内存密集型应用提供资源配置。

*M* 是“Memory（内存）”的缩写。

本系列的主要特性包括：
- *大页内存（Hugepages）* —— 使用大页内存以提升内存访问性能。
- *可突发 CPU 性能* —— 工作负载具备基准计算性能，并在存在富余计算资源时允许突发至基准之上。
- *vCPU 与内存配比（1:8）* —— 1:8 的 vCPU 与内存比例，大幅减少单节点上的资源争用干扰。

### RT 系列

RT 系列为实时（realtime）应用（如 Oslat）提供资源支持。

*RT* 是“realtime（实时）”的缩写。

此类实例类型要求底层节点具备运行实时应用的能力。

本系列的主要特性包括：
- *大页内存（Hugepages）* —— 使用大页内存以提升内存访问性能。
- *独占 CPU* —— 为每个 vCPU 独占分配物理核心，为工作负载提供稳定、高性能的计算保障。
- *隔离的模拟器线程* —— 将 Hypervisor 模拟器线程与 vCPU 隔离，降低模拟开销对工作负载的影响。
- *vCPU 与内存配比（1:4）* —— 从 `medium` 规格起采用 1:4 的 vCPU 与内存比例。

## 实例配置文件资源（Instance Profile）

Cozystack 提供以下偏好设置（preference）资源：

名称 | 客户机操作系统
-----|---------
alpine | Alpine
centos.7 | CentOS 7
centos.7.desktop | CentOS 7
centos.stream10 | CentOS Stream 10
centos.stream10.desktop | CentOS Stream 10
centos.stream8 | CentOS Stream 8
centos.stream8.desktop | CentOS Stream 8
centos.stream8.dpdk | CentOS Stream 8
centos.stream9 | CentOS Stream 9
centos.stream9.desktop | CentOS Stream 9
centos.stream9.dpdk | CentOS Stream 9
cirros | Cirros
fedora | Fedora (amd64)
fedora.arm64 | Fedora (arm64)
opensuse.leap | OpenSUSE Leap
opensuse.tumbleweed | OpenSUSE Tumbleweed
rhel.10 | Red Hat Enterprise Linux 10 Beta (amd64)
rhel.10.arm64 | Red Hat Enterprise Linux 10 Beta (arm64)
rhel.7 | Red Hat Enterprise Linux 7
rhel.7.desktop | Red Hat Enterprise Linux 7
rhel.8 | Red Hat Enterprise Linux 8
rhel.8.desktop | Red Hat Enterprise Linux 8
rhel.8.dpdk | Red Hat Enterprise Linux 8
rhel.9 | Red Hat Enterprise Linux 9 (amd64)
rhel.9.arm64 | Red Hat Enterprise Linux 9 (arm64)
rhel.9.desktop | Red Hat Enterprise Linux 9 Desktop (amd64)
rhel.9.dpdk | Red Hat Enterprise Linux 9 DPDK (amd64)
rhel.9.realtime | Red Hat Enterprise Linux 9 Realtime (amd64)
sles | SUSE Linux Enterprise Server
ubuntu | Ubuntu
windows.10 | Microsoft Windows 10
windows.10.virtio | Microsoft Windows 10 (virtio)
windows.11 | Microsoft Windows 11
windows.11.virtio | Microsoft Windows 11 (virtio)
windows.2k16 | Microsoft Windows Server 2016
windows.2k16.virtio | Microsoft Windows Server 2016 (virtio)
windows.2k19 | Microsoft Windows Server 2019
windows.2k19.virtio | Microsoft Windows Server 2019 (virtio)
windows.2k22 | Microsoft Windows Server 2022
windows.2k22.virtio | Microsoft Windows Server 2022 (virtio)
windows.2k25 | Microsoft Windows Server 2025
windows.2k25.virtio | Microsoft Windows Server 2025 (virtio)


## 自定义开发实例类型与配置文件

如需了解如何自定义或创建你自己的实例类型（instancetype）和偏好设置（preference），
请参阅[开发者指南](/docs/v1.7/development/)。
