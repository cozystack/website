---
title: 用于备份的 SeaweedFS 容量规划
linkTitle: 备份容量规划
description: 为持续 WAL 归档规划 SeaweedFS 实例容量：存储桶容量估算、监控实例的告警规则以及扩容方法。
weight: 30
source_digest: sha256:a6fbd7773f6079ce070ba9a82cf1ba7d3f230d08d58ddf8fe342a1a8500c5de1
l10n: mt
translation_review: auto-reviewed
---

SeaweedFS 实例默认启动 2 个卷服务器，每个配置 `volume.size: 10Gi` 且 `replicationFactor: 2`，因此写入的每个字节都会同时落在两台服务器上，整个实例实际可容纳的对象略小于 10 GiB。这对于偶尔的备份和恢复已经足够，但无法满足持续写入的 Postgres 集群进行连续 WAL 归档的需求：WAL 全天候归档并在整个保留窗口内持续保存，存储桶会一直增长直至填满整个保留期，默认规格的实例早在到达窗口末尾之前就会耗尽空间。

卷服务器停止接收写入有两种途径。当可用磁盘空间低于 `minFreeSpacePercent`（5%）时（每分钟检查一次），其上的所有卷都会转为只读且不再接收新卷，因此在该服务器上有副本的所有存储桶都会同时停止写入。在此之前，卷服务器还可能耗尽卷槽位：已有卷会继续接收写入直到各自达到 `master.volumeSizeLimitMB`，所有卷都写满的存储桶需要申请新卷，而没有剩余空间再容纳一个达到上限大小的卷的服务器将无法承载它。当没有任何服务器可以承载新卷时，master 会记录 `Not enough data nodes found`，该存储桶的所有上传都会失败。即使磁盘仍有一半空闲，槽位也可能提前耗尽：卷服务器会按完整的卷大小上限计入其持有的每个卷，因此其他存储桶中几乎为空的卷也会阻碍某个存储桶扩容。随后 `barman-cloud-wal-archive` 在每个段上都会失败，WAL 段积压在 Postgres 卷上，最终在卷写满时导致数据库宕机。

## 估算存储桶所需容量

对于每个归档到该实例的 Postgres 集群，存储桶需要容纳整个保留窗口内的 WAL 以及窗口内的所有基础备份：

```text
bucket ≈ WAL per day × retention days + database size × (base backups in the window + 1)
```

运行中集群压缩前的日均 WAL 产生速率（单位：字节/天）大致等于一天内归档的段数乘以 16 MiB 的段大小。该计数还包含较小的历史文件和 backup-label 文件，求和涵盖当天担任过主节点的所有 Pod：

```promql
sum by (namespace, job) (increase(cnpg_pg_stat_archiver_archived_count{namespace="<namespace>"}[1d])) * 16 * 1024 * 1024
```

平台默认的备份策略使用 gzip 压缩 WAL 和基础备份，因此实际存储大小会更小，压缩比取决于数据内容；而备份到自选对象存储的集群除非在其 ObjectStore 中另行配置，否则以未压缩形式存储。默认的 `retentionPolicy` 为 `30d`，因此一个每天产生 4 GB WAL 的集群，仅 WAL 就需要约 120 GB，尚未计入基础备份。

在 `replicationFactor: 2` 且有 2 台卷服务器的情况下，每台服务器都保存一份完整副本，因此每台卷服务器都必须能容纳上述所有存储桶之和。请合理设置 `volume.size`，使总和始终低于其 95%，并在此基础上为仍在增长的每个存储桶预留余量：在 `replicationFactor: 2` 下，一次扩容会在每台服务器上占用 3 个大小为 `master.volumeSizeLimitMB` 的卷。

## 监控实例的告警规则

通用的 `KubePersistentVolumeFillingUp` 告警无法覆盖这一场景。它在剩余空间低于 3% 时触发，而卷服务器在 5% 时就会停写，或者在磁盘半空时因槽位耗尽而停写；而且其提前预警依赖磁盘持续写入增长，一旦写入失败便不再增长。因此每个实例自带了专属告警规则：

- `SeaweedFSVolumeServerDiskLow`（warning）：卷服务器在触及 `minFreeSpacePercent` 预留线前剩余可用磁盘空间不足 10%。
- `SeaweedFSVolumeServerFull`（warning）：卷服务器无法再承载新卷——要么已触及预留线（所有卷变为只读），要么已无剩余槽位（该服务器上卷已写满的存储桶停止接收写入）。
- `SeaweedFSWritesFailing`（critical）：master 连续 15 分钟在每个 5 分钟窗口内均出现写入分配失败。其间其他写入仍可能成功。常见原因是某个存储桶已无可用可写卷且 master 无法为其扩容，导致其上传全部失败；持续不断新建存储桶（每个新桶在首批卷扩容期间偶发数次选址失败）也会呈现类似现象。

在 Postgres 侧，当 WAL 归档持续失败时会触发 `LastFailedArchiveTime`，随着积压的 WAL 填满 Postgres 卷则会触发 `KubePersistentVolumeFillingUp`。

## 扩容实例

调大 SeaweedFS 应用上的 `volume.size`。升级会就地扩展每个卷服务器的 PVC，这要求所使用的 StorageClass 支持卷扩容。Postgres 会持续重试积压在本地卷上的 WAL 段，一旦 master 能够再次为存储桶扩容，归档就会自动追平。
