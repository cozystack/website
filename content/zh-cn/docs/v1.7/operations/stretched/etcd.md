---
title: 调优 etcd 超时参数
linkTitle: etcd 配置
description: 在跨数据中心延展集群中运行 etcd 所需的参数
weight: 10
aliases:
- /docs/v1.7/stretched/etcd
source_digest: sha256:a39e32c298592261b39b615ec84c4e7d353031d7191b7ca430972f9334fb198a
l10n: mt
translation_review: auto-reviewed
---

## 潜在问题

**etcd** 是用于关键数据的可靠键值存储，也是 Kubernetes API 服务器存放数据的位置。
只有在达到法定人数（quorum）的节点确认写入后，数据才会被视为已写入。同时，etcd 会持续检查集群中是否存在 leader，并确保每个节点都清楚 leader 是谁。通常情况下，etcd 集群运行在同一数据中心的节点上（网络延迟很低），因此默认超时参数旨在尽可能快地报告故障。在节点分布于不同数据中心的延展集群中，网络往返时延（RTT）要高得多，默认超时可能触发误报，使集群误以为发生了网络分区。此时数据仍然一致，但 etcd 会进入只读模式以防止脑裂。如果这种情况频繁发生，许多其他 Kubernetes 组件就会开始报错，并输出难以定位的泛化错误信息。

## 配置

为防止频繁触发 leader 重新选举，需要在 etcd 配置中调整以下参数：

* `heartbeat-interval`——两次心跳之间的时间间隔
* `election-timeout`——发起新一轮选举前等待心跳的超时时间

etcd 命令行参数示例：

```
--election-timeout=10000 --heartbeat-interval=1000
```

## Talos 示例

当使用 `talm` 管理 Talos 节点时，在模板的 `cluster.etcd` 节中添加上述参数：

```yaml
cluster:
  etcd:
    extraArgs:
      heartbeat-interval: "1000"
      election-timeout: "10000"
```
