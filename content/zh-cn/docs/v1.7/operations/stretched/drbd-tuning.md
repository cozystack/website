---
title: LINSTOR DRBD 配置
linkTitle: LINSTOR DRBD
description: 在跨数据中心延展集群中运行 LINSTOR 所需的参数
weight: 30
aliases:
- /docs/v1.7/stretched/linstor
- /docs/v1.7/operations/stretched/linstor
source_digest: sha256:85ce8eb687597ab1a87b428e8983d4935daca95ffd04b565e8c23803942a82f3
l10n: mt
translation_review: auto-reviewed
---

## 简介

本指南介绍在跨数据中心延展（分布式）Cozystack 集群中使用 LINSTOR 存储所需的配置。

DRBD（Distributed Replicated Block Device，分布式复制块设备）是一个基于网络的内核级块设备复制系统。
LINSTOR 服务器负责管理 DRBD 卷，包括跨节点的创建、删除与编排。

## 使用 DRBD 面临的挑战

DRBD 只有在数据写入达到法定人数（quorum）的节点后，才认为数据已成功写入。
但由于它向终端用户呈现为块设备，如果节点数量不足以建立法定人数，它必须在给定超时时间内返回错误。

潜在问题在于，默认超时参数是针对高带宽、低延迟的局域网调优的。
在跨数据中心通信场景下，由于网络拥塞，远端节点的确认响应可能需要更长时间。
这与 `etcd` 在延展集群环境下的行为类似——默认超时容易引发误报的法定人数丢失。

一旦单个 DRBD 设备被报告为丢失法定人数，Piraeus HA 控制器就会隔离（fence）该节点，以防其他工作负载故障。
这可能导致工作负载无法调度，甚至引发再平衡风暴。

## 配置

最高效的方法是使用 `linstor controller drbd-options` 命令为 LINSTOR 集群设置全局连接参数。
该命令会立即将设置应用到所有现有 DRBD 资源，无需逐一调整或重启：

```bash
# Applies to existing DRBD resources as well
linstor controller drbd-options --connect-int 15 --ping-int 15 --ping-timeout 20 --drbd-timeout 120
```

这些参数值针对延迟高于典型局域网的跨数据中心环境进行了调优。

| 参数 | 含义 | 默认值 | 推荐值 |
|---|---|---|---|
| `--connect-int` | 两次 TCP 连接尝试之间的间隔（单位：秒）。 | 10 | 15 |
| `--ping-int` | 两次保活 ping 之间的间隔（单位：秒）。 | 10 | 15 |
| `--ping-timeout` | 判定对端宕机前等待 ping 响应的时间（单位：0.1 秒）。 | 5 | 20 |
| `--drbd-timeout` | 触发超时前等待网络响应的最长时间（单位：0.1 秒）。 | 60 | 120 |

调整这些参数有助于避免延展集群中出现不必要的节点隔离和工作负载中断。

另请参阅[通用 DRBD 调优](/docs/v1.7/storage/drbd-tuning/)指南。
