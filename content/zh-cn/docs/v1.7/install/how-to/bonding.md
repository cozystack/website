---
title: 如何配置网络绑定（LACP）
linkTitle: 配置网络绑定（LACP）
description: 如何配置 LACP（802.3ad）网络绑定以实现链路聚合与冗余
weight: 120
source_digest: sha256:973e0d7b6770c1340956d5ab0fcf3b219b036dd10d8639a0eafc8065514c85cb
l10n: mt
translation_review: auto-reviewed
---

网络绑定（bonding）允许将多个物理网络接口合并为单个逻辑接口，从而提升带宽并提供链路冗余。

LACP（链路聚合控制协议，IEEE 802.3ad）是最常见的绑定模式，可与网络交换机动态协商链路聚合。

{{% alert color="warning" %}}
LACP 需要在服务器和网络交换机两侧同时配置。
请确保交换机已为服务器所连端口配置对应的 LACP 端口聚合组（port-channel）。
{{% /alert %}}

## 识别网络接口

运行 `talm template` 后，生成的节点配置文件会包含一段列出已发现网络接口的注释块：

```yaml
machine:
  network:
    # -- Discovered interfaces:
    # eno1:
    #   hardwareAddr: aa:bb:cc:dd:ee:f0
    #   busPath: 0000:02:00.0
    #   driver: tg3
    #   vendor: Broadcom Inc. and subsidiaries
    #   product: NetXtreme BCM5719 Gigabit Ethernet PCIe
    # eno2:
    #   hardwareAddr: aa:bb:cc:dd:ee:f1
    #   busPath: 0000:02:00.1
    #   driver: tg3
    #   vendor: Broadcom Inc. and subsidiaries
    #   product: NetXtreme BCM5719 Gigabit Ethernet PCIe
    # eth0:
    #   hardwareAddr: aa:bb:cc:dd:ee:f2
    #   busPath: 0000:04:00.0
    #   driver: bnx2x
    #   vendor: Broadcom Inc. and subsidiaries
    #   product: NetXtreme II BCM57810 10 Gigabit Ethernet
    # eth1:
    #   hardwareAddr: aa:bb:cc:dd:ee:f3
    #   busPath: 0000:04:00.1
    #   driver: bnx2x
    #   vendor: Broadcom Inc. and subsidiaries
    #   product: NetXtreme II BCM57810 10 Gigabit Ethernet
```

选择要绑定的接口。通常这些接口是速率相同且连接到同一台交换机或交换机堆叠的端口。记录下 `busPath` 的值，后续配置会用到。

## 两种配置方式

你可以在 `values.yaml` 中定义绑定，使其适用于模板渲染的所有节点；也可以手动将其写入单个节点的配置文件中。

当各节点配置相同时，建议优先使用 `values.yaml`——这种配置在重新运行 `talm template` 后仍会保留，而重新运行该命令会重新生成节点文件并覆盖手动修改。
仅当某台机器与其他节点存在差异时，才直接修改单个节点文件。

通过 `values.yaml` 配置需要 Talm v0.34+ 且 `templateOptions.talosVersion` 为 `v1.12` 或更高版本。

## 在 values.yaml 中配置网络绑定

```yaml
network:
  extraLinks:
    - interface: bond0
      bond:
        interfaces: [eth0, eth1]
        mode: 802.3ad
        xmitHashPolicy: encap3+4
        miimon: 100
        updelay: 200
        downdelay: 200
      addresses:
        - 192.168.100.11/24
      routes:
        - gateway: 192.168.100.1
```

两个成员网卡将不再保留各自的独立配置——绑定从接口（bond slave）不携带任何地址配置。
正因如此，将已配置地址的网卡移入绑定时，必须重新声明其地址信息：当前持有 IP 地址的成员网卡需在绑定条目中列出这些地址，持有默认路由的成员网卡也需列出对应的 `routes` 条目。
若遗漏其中任意一项，渲染过程会中止并指明需要迁移的配置项，从而避免应用导致节点断网的配置。

VLAN 可直接挂载在同一绑定条目下，每个子接口均可拥有独立的地址、MTU 和路由：

```yaml
network:
  extraLinks:
    - interface: bond0
      bond:
        interfaces: [eth0, eth1]
        mode: 802.3ad
      addresses:
        - 192.168.100.11/24
      routes:
        - gateway: 192.168.100.1
      vlans:
        - vlanId: 100
          addresses:
            - 10.0.0.11/24
```

对于浮动 IP，只需指定 VIP 所属的链路名称，无需在接口配置中重复声明：

```yaml
floatingIP: 192.168.100.10
vipLink: bond0
```

在首次应用配置时（此时节点上尚未创建绑定接口），建议设置 `vipLink`。
绑定接口创建完成后，自动发现机制会自行查找子网包含该地址的链路。
如需配置多个 VIP，可在 `vips` 下逐一列出，并为每个 VIP 指定对应链路。

{{% alert color="info" %}}
共享的 `values.yaml` 中不应包含按节点区分的地址。
节点完成配置后，自动发现机制会回读其地址并在渲染结果中保留——因此 `extraLinks` 仅在首次应用或添加节点尚未拥有的新链路时才需要使用。
{{% /alert %}}

## 在节点文件中配置网络绑定

编辑生成的节点配置文件（例如 `nodes/node1.yaml`），将默认的 `machine.network.interfaces` 部分替换为绑定配置。
请注意，重新运行 `talm template` 会重新生成这些文件，因此请仅对确实存在差异的节点进行此类手动编辑：

```yaml
machine:
  network:
    interfaces:
      - interface: bond0
        dhcp: false
        bond:
          mode: 802.3ad
          adSelect: bandwidth
          miimon: 100
          updelay: 200
          downdelay: 200
          minLinks: 1
          xmitHashPolicy: encap3+4
          deviceSelectors:
            - busPath: "0000:04:00.0"
            - busPath: "0000:04:00.1"
        addresses:
          - 192.168.100.11/24
        routes:
          - network: 0.0.0.0/0
            gateway: 192.168.100.1
```

### 绑定参数说明

| 参数 | 值 | 说明 |
| --- | --- | --- |
| `mode` | `802.3ad` | LACP——与交换机协商的动态链路聚合 |
| `adSelect` | `bandwidth` | 按最高总带宽选择活动聚合器 |
| `miimon` | `100` | 链路监测间隔（毫秒） |
| `updelay` | `200` | 链路恢复后变为活动状态的延迟时间（毫秒） |
| `downdelay` | `200` | 链路故障后判定为断开的延迟时间（毫秒） |
| `minLinks` | `1` | 保持绑定接口处于启用状态所需的最少活动链路数 |
| `xmitHashPolicy` | `encap3+4` | 按 IP 和 TCP/UDP 端口进行哈希，以在链路间分发负载 |

### 选择成员接口

推荐通过 `deviceSelectors` 按 PCI 总线路径选择绑定成员。
这种方式比接口名称更可靠，因为接口名称在重启后可能会发生变化：

```yaml
bond:
  deviceSelectors:
    - busPath: "0000:04:00.0"
    - busPath: "0000:04:00.1"
```

也可以按接口名称选择：

```yaml
bond:
  interfaces:
    - eth0
    - eth1
```

或者按硬件地址（MAC 地址）选择：

```yaml
bond:
  deviceSelectors:
    - hardwareAddr: "aa:bb:cc:dd:ee:f2"
    - hardwareAddr: "aa:bb:cc:dd:ee:f3"
```

## 在网络绑定之上配置 VLAN

你可以在绑定接口之上创建 VLAN 接口，用于隔离不同类型的流量（例如管理、存储和租户网络）：

```yaml
machine:
  network:
    interfaces:
      - interface: bond0
        dhcp: false
        bond:
          mode: 802.3ad
          adSelect: bandwidth
          miimon: 100
          updelay: 200
          downdelay: 200
          minLinks: 1
          xmitHashPolicy: encap3+4
          deviceSelectors:
            - busPath: "0000:04:00.0"
            - busPath: "0000:04:00.1"
        addresses:
          - 192.168.100.11/24
        routes:
          - network: 0.0.0.0/0
            gateway: 192.168.100.1
        vlans:
          - vlanId: 100
            addresses:
              - 10.0.0.11/24
```

## 在网络绑定上配置浮动 IP（VIP）

对于控制平面节点，将 `vip` 配置段放在用于集群 API 端点的接口（或 VLAN）下：

```yaml
machine:
  network:
    interfaces:
      - interface: bond0
        dhcp: false
        bond:
          mode: 802.3ad
          adSelect: bandwidth
          miimon: 100
          updelay: 200
          downdelay: 200
          minLinks: 1
          xmitHashPolicy: encap3+4
          deviceSelectors:
            - busPath: "0000:04:00.0"
            - busPath: "0000:04:00.1"
        addresses:
          - 192.168.100.11/24
        routes:
          - network: 0.0.0.0/0
            gateway: 192.168.100.1
        vip:
          ip: 192.168.100.10
```

请确保此浮动 IP 与 `values.yaml` 中配置的一致。

## 应用配置

编辑完所有节点文件后，按常规方式应用配置：

```bash
talm apply -f nodes/node1.yaml -i
talm apply -f nodes/node2.yaml -i
talm apply -f nodes/node3.yaml -i
```

{{% alert color="info" %}}
`-i`（`--insecure`）参数仅在首次应用配置、节点处于维护模式时需要。
对于已初始化的节点，请省略该参数：`talm apply -f nodes/node1.yaml`。
{{% /alert %}}
