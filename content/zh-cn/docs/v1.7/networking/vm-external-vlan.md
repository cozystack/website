---
title: 将虚拟机接入外部 VLAN
linkTitle: 虚拟机外部 VLAN
description: 将虚拟机桥接到物理路由 VLAN，使其与外部硬件共享广播域，并说明为何 macvlan 无法用于此场景。
weight: 35
source_digest: sha256:8d0a1c9ad48050573071425045f1d2534d4ac3dca1d3f922b2c2793055b00eb6
l10n: mt
translation_review: auto-reviewed
---

本文介绍如何将 Cozystack 虚拟机（[`vm-instance`](/docs/v1.7/virtualization/vm-instance/) 应用）直接接入外部物理路由 VLAN——即当虚拟机需要与外部硬件（如许可服务器、存储设备或集群外管理的网关）处于同一二层（L2）广播域，并直接分配该 VLAN 子网地址而非集群覆盖网络地址时所需的接入方式。

Cozystack 虚拟机默认仅使用覆盖网络（Pod 网络，以及可选的 KubeOVN [VPC 子网](/docs/v1.7/networking/vpc/)）。将虚拟机桥接到物理 VLAN 属于另一种模式，且存在一个容易忽略的约束：**必须使用 Linux 网桥配合 `bridge` CNI 插件，不能使用 `macvlan`。** 下文说明原因并提供可行的配置步骤。

## 为何使用 `bridge` 而非 `macvlan`

KubeVirt 默认通过**桥接绑定（bridge binding）**将虚拟机网络接口接入辅助网络（`vm-instance` chart 为 `.spec.networks` 中的每个网络均生成此绑定方式）。采用桥接绑定时，虚拟机客体系统自身的 MAC 地址会直接出现在链路上——launcher Pod 不会对其进行伪装或转换。

`macvlan` 与这一模型不兼容。`macvlan` 严格依据 macvlan 子接口自身的 MAC 地址分发入站数据帧。由于 KubeVirt 发送到链路上的是*客体机*的 MAC 而非 macvlan 子接口的 MAC，网关或其他主机返回的应答帧到达父接口时目标 MAC 为客体机 MAC，匹配不到任何 macvlan 子接口，最终在到达虚拟机之前就被静默丢弃。表现为客体机能发包（在父接口上用 `tcpdump` 可以看到发出的 ARP 请求和 ping 包），却永远收不到回包（网关的邻居表项始终处于 `FAILED` 状态）。此外，宿主机也无法通过父接口访问 macvlan 子接口，因此虚拟机也无法访问绑定在父接口 IP 上的宿主机服务。

**Linux 网桥**不存在这一限制：它会根据学习到的 MAC 地址在所有桥接端口之间转发数据帧，因此客体机 MAC 可达，且宿主机可以在网桥自身配置 IP 以与虚拟机通信。只需将 VLAN 子接口加入网桥，并让 `bridge` 类型的 NetworkAttachmentDefinition 指向该网桥即可。

## 概述

该方案由三部分协同构成：

1. **每个节点上的 Linux 网桥**：将带标签的 VLAN 子接口加入该网桥。这属于节点级网络配置，由节点部署工具（netplan、Talos 机器配置或 systemd-networkd）配置，不由 Cozystack chart 管理。
2. **`bridge` 类型的 `NetworkAttachmentDefinition`**：引用上述网桥，创建在虚拟机所在的租户命名空间内。
3. **`vm-instance` 应用**：在 `.networks` 中按名称引用该 NetworkAttachmentDefinition，并通过 cloud-init 为客体机配置静态地址。

## 前置条件

- 已启用 `multus` 包（提供 `NetworkAttachmentDefinition` CRD 及辅助网络接线能力）。
- 每个节点的 `/opt/cni/bin` 目录下存在 `bridge` CNI 插件。`multus` 包会在所有平台上自动部署该插件；有关其部署内容及关闭选项，请参阅 [multus 包 README](https://github.com/cozystack/cozystack/blob/main/packages/system/multus/README.md)，若你自行管理 `/opt/cni/bin`，请务必在升级集群前阅读。可执行 `ls /opt/cni/bin/bridge` 验证；若缺少该二进制文件，NetworkAttachmentDefinition 会报错 `failed to find plugin "bridge" in path [/opt/cni/bin]`。
- 该路径不包含 IPAM 插件——IP 地址在客体机内部配置，而非由 CNI 分配。请提前为每台虚拟机规划静态地址。

## 1. 在节点上创建 Linux 网桥

创建一个网桥，并将带标签的 VLAN 子接口加入其中。VLAN 子接口本身不配置 IP 地址；网桥本身可按需配置宿主机在该 VLAN 上的地址（可选，但有助于排查网关连通性以及支持虚拟机访问宿主机侧服务）。

以下示例基于 Ubuntu/Debian 节点的 netplan，VLAN ID 和子网仅为示意（`203.0.113.0/24`、VLAN 100、网关 `203.0.113.1`）。如使用其他上行网卡名称，或使用 Talos / `systemd-networkd` 进行配置，请相应调整：

```yaml
network:
  version: 2
  vlans:
    # Tagged VLAN sub-interface, no address of its own — enslaved to the bridge.
    uplink.100:
      id: 100
      link: uplink
  bridges:
    br100:
      interfaces:
        - uplink.100
      # Optional host presence on the VLAN. Keep the node's default route on
      # its management interface — do not add a default route here.
      addresses:
        - 203.0.113.2/24
```

注意事项：

- 节点的**默认路由必须保留在管理接口上。** 网桥地址（如配置）仅用于 VLAN 内部连通，切勿在此添加第二条默认网关。
- 当接口仍被占用时（例如 `virt-launcher` Pod 正在使用此前的 `macvlan` 挂载），`netplan apply` 无法将该接口移入网桥。请先移除占用者（删除 VMI 使 launcher 释放接口），再重新配置。
- 节点重启后，`systemd-networkd` 可能在链路尚未真正就绪前就短暂报告网桥为“routable”。如果虚拟机在启动时就必须立即可用该 VLAN，请在启动前加入连通性检测，或重复运行 `netplan apply` 直至网关可通。

## 2. 创建 NetworkAttachmentDefinition

在承载虚拟机的租户命名空间中创建一个 `bridge` 类型的 NetworkAttachmentDefinition。`vm-instance` chart 仅在**虚拟机自身的命名空间**内按名称解析网络，因此每个需要在该 VLAN 上运行虚拟机的租户命名空间都必须创建一份。

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: vlan100
  namespace: tenant-example
spec:
  config: |
    {
      "cniVersion": "0.3.1",
      "type": "bridge",
      "bridge": "br100",
      "ipam": {}
    }
```

- `bridge` 必须与第 1 步中的网桥名称一致（此处为 `br100`）。
- `ipam: {}`——不在集群侧分配地址，由客体机自行配置（第 3 步）。

## 3. 挂载到虚拟机并分配静态地址

在 `vm-instance` 的 values 中按名称引用该 NetworkAttachmentDefinition。由于此 VLAN 不含 DHCP 服务器，静态地址需写入 cloud-init 的 `userData`（`cloudInit`），由客体机首次启动时配置，同时保持 `netplanDhcp` 关闭（参见[注意事项](#gotchas)）：

```yaml
# vm-instance values
instanceType: u1.medium
instanceProfile: ubuntu
disks:
  - name: example-system
networks:
  - name: vlan100
cloudInit: |
  #cloud-config
  write_files:
    - path: /etc/netplan/60-vlan100.yaml
      permissions: "0600"
      content: |
        network:
          version: 2
          ethernets:
            # Match the second NIC (the pod-network NIC is the first). Use the
            # interface that comes up without a DHCP lease.
            enp2s0:
              addresses:
                - 203.0.113.10/24
  runcmd:
    - netplan apply
```

虚拟机最终会拥有两张网卡：始终存在的 **Pod 网络**网卡（`default`，用于集群内通信以及 `vm-instance` 的外部访问功能）和 **VLAN** 网卡。上述 `/24` 地址仅生成该 VLAN 子网的直连路由，不添加默认路由，因此客体机的出站流量仍走原有默认路径（通常为 Pod 网卡）。如果希望将 VLAN 设为客体机的默认网关，请在 VLAN 网卡下添加默认路由，并移除 Pod 网卡的默认路由。

## 注意事项

- **虚拟机为双网卡模式。** 除你声明的 `networks` 外，`vm-instance` chart 始终会附加 Pod 网络网卡；目前不支持单网卡（纯 VLAN）模式。请在客体机内配置 VLAN 网卡地址，将 Pod 网卡留给集群管理。
- **配置静态网卡的虚拟机必须保持 `netplanDhcp` 关闭。** 开启 `netplanDhcp: true` 会让 chart 生成 cloud-init network-data，以 netplan ID `cozy-en` 和 `cozy-eth` 为所有 `en*` 和 `eth*` 接口请求 DHCP。netplan 为每个 ID 生成一个 networkd 文件，而 systemd-networkd 按字典序仅应用首个匹配链路的 `.network` 文件，因此无论你编写的 netplan 文件编号为何，`10-netplan-cozy-en.network` 都会覆盖上述方案生成的 `10-netplan-enp2s0.network`，导致静态地址永远无法生效。该选项默认关闭，仅适用于所有接口均通过 DHCP 获取地址的客体机（例如接入 VPC 子网的虚拟机）。
- **重建虚拟机时 MAC 地址会变化。** 每次重新创建 VM 对象时，KubeVirt 都会生成新的客体机 MAC 地址，且 `vm-instance` 目前未提供固定 MAC 的选项。重建后，上游网关会在几分钟内保留旧 MAC 的陈旧 ARP 条目，因此重建虚拟机后短时间内出现“网关不可达”属于正常现象——请等待 ARP 条目老化（约 5 分钟），勿误判为故障。
- **宿主机到虚拟机通信。** 如果宿主机需要访问虚拟机（如代理或健康检查），请为网桥配置该 VLAN 的宿主机地址（第 1 步）——直接通过裸 VLAN 子接口与网桥挂载的客体机通信并不会像 `macvlan` 用户预期的那样生效。

## 参见

- [为虚拟机挂载 GPU](/docs/v1.7/virtualization/gpu/)——向同一虚拟机透传 NVIDIA GPU 和 vGPU 配置。
- [网络架构](/docs/v1.7/networking/architecture/)——了解默认覆盖网络数据平面的构建方式。
- KubeVirt 用户指南：[Interfaces and Networks](https://kubevirt.io/user-guide/network/interfaces_and_networks/)——桥接绑定与其他绑定方式的对比。
