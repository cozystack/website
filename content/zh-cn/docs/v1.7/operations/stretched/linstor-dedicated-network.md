---
title: 使用 LINSTOR 为分布式存储配置专用网络
linkTitle: 分布式存储网络
description: 配置 LINSTOR 优先使用本地链路传输存储流量，并在跨数据中心时回退至数据中心互联链路
weight: 40
source_digest: sha256:9e0857c325c861e73d2b6e3eff225debe3c30d0eae230fd14e773342800213f8
l10n: mt
translation_review: auto-reviewed
---

## 简介

本指南介绍如何提升分布式 Cozystack 集群的存储可靠性与性能。

在超融合集群中，通常会为存储流量划分专用网络。
然而，在多个数据中心之间部署独立的存储专线并不总是可行。

如果缺少跨数据中心的专用存储链路，你通常有两个选择：

- 让每个数据中心的存储节点彼此隔离；
- 让存储流量与其他工作负载共享现有的上行链路。

本指南演示如何配置 LINSTOR：在每个数据中心内部使用专用网络传输存储流量，在需要跨数据中心传输时则回退到共享链路。


## 前置条件

本指南建立在[为 LINSTOR 配置专用网络](/docs/v1.7/storage/dedicated-network/)指南的基础上，
补充了面向多数据中心环境的方法与配置模式。
在应用本指南中的配置前，请务必先理解节点网络接口与连接路径的工作原理，
建议先通读前一篇指南以了解这些概念的详细说明。

要根据节点所在位置应用不同的节点连接设置，需要先为节点打上相应标签。
具体操作请参考[拓扑节点标签指南](/docs/v1.7/operations/stretched/labels/)。
本指南使用 `topology.kubernetes.io/zone` 标签来区分不同的数据中心。

## 连接配置

本示例包含三个数据中心：`dc1`、`dc2` 和 `dc3`。各数据中心之间通过直连光纤互联，对应的网络接口名为 `region10g`。`dc1` 和 `dc2` 内的节点接有独立的存储交换机，并配备专用于存储流量的网卡 `san`。`dc3` 没有专用存储交换机，因此 `dc3` 内节点之间的所有流量都通过默认网络路由；为了连接其他数据中心，`dc3` 部署了一台接入直连光纤的 VPN 服务器，且 `dc3` 中的节点配有一个使用 `region10g` 网段 IP 的 VLAN 接口。

考虑这一包含 `dc1`、`dc2` 和 `dc3` 三个数据中心的场景：

-   各数据中心通过直连光纤互联，在节点上呈现为名为 `region10g` 的接口。
-   `dc1` 和 `dc2` 中的节点连接到专用存储交换机，并使用独立的 `san` 接口专门承载存储流量。
-   `dc3` 缺少专用存储网络，`dc3` 内部的所有流量均使用默认网络。

基于该拓扑，最优的存储流量路由策略为：

-   `dc1` 和 `dc2` 中的节点使用 `san` 接口进行本地存储复制。
-   `dc3` 中的节点使用默认网络接口进行本地存储复制，避免经由 VPN 服务器产生多余跳转。
-   跨数据中心的存储流量统一走 `region10g` 接口。

以下是实现该逻辑的 LINSTOR 自定义资源定义（CRD）：

```yaml
---
apiVersion: piraeus.io/v1
kind: LinstorNodeConnection
metadata:
  name: intra-datacenter
spec:
  selector:
  - matchLabels:
    - key: topology.kubernetes.io/zone
      op: Same
    - key: topology.kubernetes.io/zone
      op: In
      values:
      # Only these datacenters have the `san` interface
      - dc1
      - dc2
  paths:
  - name: intra-datacenter
    interface: san

# Nodes in `dc3` use the default network.
# No special connection is needed for replication within that datacenter.

---
apiVersion: piraeus.io/v1
kind: LinstorNodeConnection
metadata:
  name: cross-datacenter
spec:
  selector:
  - matchLabels:
    - key: topology.kubernetes.io/zone
      op: NotSame
  paths:
  - name: cross-datacenter
    interface: region10g
```

应用该配置后，可以检查生成的连接路径：

```console
LINSTOR ==> node-connection list
╭─────────────────────────────────────────────────────╮
┊ Node A ┊ Node B ┊ Properties                        ┊
╞═════════════════════════════════════════════════════╡
┊ node01 ┊ node02 ┊ last-applied=["Paths/intra-dat... ┊
┊ node01 ┊ node03 ┊ last-applied=["Paths/cross-dat... ┊
┊ node01 ┊ node04 ┊ last-applied=["Paths/cross-dat... ┊
....
```

`dc3` 数据中心内部的节点对不会配置自定义节点连接，而是直接使用默认接口。
