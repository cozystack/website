---
title: 在 LINSTOR 中配置 DRBD 重同步控制器
linkTitle: 配置 DRBD
description: 了解如何在 LINSTOR 中调优 DRBD 重同步控制器参数以加快同步速度
weight: 20
source_digest: sha256:808c879aa1bbbda5781f4afbca3b70d0ae6a23048de9dee7d6ed9f77c4079ae0
l10n: mt
translation_review: auto-reviewed
---

Cozystack 管理员可以通过为 LINSTOR Controller 设置调优参数，
来调整 DRBD 的同步性能。

这样可以在不压垮复制网络或存储后端的前提下，优化数据重同步速度。

关于所有可用参数的详细说明和调优建议，请参阅 LINBIT 官方指南：
[Tuning the DRBD Resync Controller](https://kb.linbit.com/drbd/tuning-the-drbd-resync-controller/)。

如果是多数据中心部署，请同时阅读 [多数据中心 DRBD 配置](/docs/v1.7/operations/stretched/drbd-tuning/)。

## 10G 网络推荐配置

对于使用万兆（10G）网络互联的集群，推荐采用以下最优参数值：

```bash
linstor controller set-property DrbdOptions/Net/max-buffers          36864
linstor controller set-property DrbdOptions/Net/rcvbuf-size          10485760
linstor controller set-property DrbdOptions/Net/sndbuf-size          10485760
linstor controller set-property DrbdOptions/PeerDevice/c-fill-target 2048
linstor controller set-property DrbdOptions/PeerDevice/c-max-rate    737280
linstor controller set-property DrbdOptions/PeerDevice/c-min-rate    245760
linstor controller set-property DrbdOptions/PeerDevice/resync-rate   245760
linstor controller set-property DrbdOptions/PeerDevice/c-plan-ahead  10
```

-   `c-max-rate` 的单位为 KiB/s，应与磁盘最大持续吞吐量或网络吞吐量（取两者中较低值）相匹配。
    示例中的 `737280` 对应 720 MiB/s。  
-   `c-min-rate` 和 `resync-rate` 的单位同样为 KiB/s，建议设置为 `c-max-rate` 的大约三分之一。
