---
title: 备份类（Backup Classes）
linkTitle: 备份类
description: 平台托管的 cozy-default BackupClass：覆盖范围、租户引用方式及管理员覆盖路径。
weight: 31
aliases:
- /docs/v1.7/operations/services/managed-app-backup-configuration
- /docs/v1.7/operations/services/velero-backup-configuration
source_digest: sha256:218aad03dfede2f6593c3a4ee0846cf8527ba7b8564de1bc3caa0145da04942a
l10n: mt
translation_review: auto-reviewed
---

Cozystack 内置了一个由平台托管的 `BackupClass`，名称为 `cozy-default`。它在安装 `backupstrategy-controller` Package 时自动创建，并引用通过 `tenant-root` 命名空间中的 `apps.cozystack.io/Bucket` CR `cozy-backups` 预置的系统托管存储桶（实际的 S3 存储桶名称由 COSI 分配，见 `BucketClaim.status.bucketName`）。

租户在 `BackupJob`、`Plan` 和 `RestoreJob` 资源中直接引用 `cozy-default`，**无需**提供 S3 凭据、端点或路径。平台会按每个 BackupJob 将系统托管的凭据 Secret 投射到租户命名空间（对于 Velero 的 `BackupStorageLocation` 等长期引用，则会周期性地投射到固定的系统命名空间列表），同时默认策略模板会将 `<namespace>/<application>` 编入每条 S3 路径，确保两个拥有同名应用的租户永不发生路径冲突。

## 支持的应用

### 已绑定至 `cozy-default`（开箱即用）

| 应用 Kind | 驱动 | 策略 CR |
|----------------------------------|--------------------------------------|----------------------------------------------------------------------------|
| `apps.cozystack.io/Postgres` | CloudNativePG（barman） | `strategy.backups.cozystack.io/CNPG` `cozy-default-cnpg` |
| `apps.cozystack.io/MariaDB` | mariadb-operator 逻辑导出 | `strategy.backups.cozystack.io/MariaDB` `cozy-default-mariadb` |
| `apps.cozystack.io/ClickHouse` | Altinity `clickhouse-backup` sidecar | `strategy.backups.cozystack.io/Altinity` `cozy-default-altinity` |
| `apps.cozystack.io/MongoDB` | Percona psmdb operator（pbm）导出 | `strategy.backups.cozystack.io/MongoDB` `cozy-default-mongodb` |
| `apps.cozystack.io/Kafka` | Kafka Admin API（topic 元数据） | `strategy.backups.cozystack.io/Kafka` `cozy-default-kafka` |
| `apps.cozystack.io/Etcd` | etcd-operator 快照 | `strategy.backups.cozystack.io/Etcd` `cozy-default-etcd` |
| `apps.cozystack.io/RabbitMQ` | RabbitMQ 定义导出（management API） | `strategy.backups.cozystack.io/Rabbitmq` `cozy-default-rabbitmq` |
| `apps.cozystack.io/Redis` | RDB 导出 Job（通过 Sentinel 发现主节点） | `strategy.backups.cozystack.io/Redis` `cozy-default-redis` |
| `apps.cozystack.io/Valkey` | RDB 导出 Job（通过 Sentinel 发现主节点） | `strategy.backups.cozystack.io/Redis` `cozy-default-redis` |
| `apps.cozystack.io/VMInstance` | Velero + kubevirt-velero-plugin | `strategy.backups.cozystack.io/Velero` `cozy-default-velero-vminstance` |
| `apps.cozystack.io/VMDisk` | Velero | `strategy.backups.cozystack.io/Velero` `cozy-default-velero-vmdisk` |

Valkey 与 Redis 运行在同一个 RedisFailover operator 上，因此 `cozy-default-redis` 同时服务两者：驱动会根据应用的 Kind 向模板传递 `.Release.Prefix`（`redis-` 或 `valkey-`），模板据此构造 Sentinel Service 以及认证和 CA Secret 名称。Valkey 备份只能恢复到 Valkey 应用，Redis 备份只能恢复到 Redis 应用。由于 Valkey Chart 不提供 TLS 选项，Valkey 导出始终以明文连接。

### 已附带但未绑定（需管理员主动启用）

| 应用 Kind | 驱动 | 策略 CR |
|----------------------------------|--------------------------------------|----------------------------------------------------------------------------|
| `apps.cozystack.io/FoundationDB` | FoundationDB operator backup_agent | `strategy.backups.cozystack.io/FoundationDB` `cozy-default-foundationdb` |

Chart 会渲染 FoundationDB 策略 CR，以便管理员在手动完成 operator 侧对接（将 `cozy-backups-creds` 挂载至 `cozy-foundationdb-operator` Deployment）后，在自定义 BackupClass 中引用它。详见下文 [FoundationDB 注意事项](#foundationdb-注意事项)。

### 各驱动的端点格式

不同 operator 期望的端点格式各不相同；`backupstrategy-controller` 渲染的策略模板会先统一解析出一个 S3 端点（通过 `backupstrategy-controller.endpoint` 辅助模板），再适配为各消费方要求的格式。对于自动预置的存储桶（`provisionBucket: true`，默认值），端点会**从 COSI 存储桶的系统凭据 Secret（`backupStorage.systemSecretName`）中派生**并强制使用 `https://`——即带有 ACME 证书的外部 S3 Ingress，这也是各备份 operator 唯一能够验证证书的端点。SeaweedFS 的集群内 S3 在 `:8333` 端口上使用自签名的“SeaweedFS CA”提供 TLS，而 Etcd Strategy 的 S3 schema 没有 `caCert` 字段，因此无法直接连接集群内端点。Chart 配置项 `backupStorage.endpoint`（完整 URL，如 `http://seaweedfs-s3.tenant-root.svc:8333`）仅作为**回退值**，用于外部 S3（`provisionBucket: false`）以及 Secret lookup 返回为空的离线 `helm template` / 预调谐渲染。解析后的端点会按消费方进行如下适配：

| 驱动 | 策略模板字段 | 格式 |
|--------|-------------------------|------|
| CNPG（Postgres） | `barmanObjectStore.endpointURL` | 完整 URL（保留协议头） |
| Etcd | `destination.s3.endpoint` | 完整 URL（保留协议头） |
| MariaDB | `storage.s3.endpoint` | 裸 `host:port`（去除协议头）；`tls.enabled` 根据协议头推导 |
| MongoDB | `s3.endpointUrl` | 完整 URL（保留协议头）；默认流程使用应用的 `backup.endpointURL`，`useSystemBucket` 流程使用驱动注入的策略坐标 |
| FoundationDB | `blobStoreConfiguration.accountName` + `urlParameters.secure_connection` | 裸 `host:port` + 推导出的安全连接标志 |
| Velero | `BackupStorageLocation.spec.config.s3Url` | 完整 URL（保留协议头） |
| ClickHouse sidecar | `S3_ENDPOINT` 环境变量 | 裸 `host:port`（来自投射的 Secret） |
| Redis（导出 Job） | `S3_ENDPOINT` 环境变量 | 裸 `host:port`（来自投射的 Secret）；无协议头时自动补全 `https://` |
| Kafka | 策略 Job 上的 `S3_ENDPOINT` 环境变量 | 完整 URL（保留协议头）；Job 中的 `curl --aws-sigv4` 在端点无协议头时自动补全 `https://`，遵循 `backupStorage.forcePathStyle`，并且针对镜像内的 curl 7.76.1 使用 `--connect-to` 对无端口 URL 签名并重定向至真实端口，从而保证带端口的端点也能通过签名校验 |

投射出的 `cozy-backups-creds.endpoint` 键会**剥离协议头**，以便 Chart 生成的 sidecar（如 ClickHouse）直接消费。需要完整 URL 的驱动则接收上述解析后的端点——自动预置存储桶时派生自 COSI 系统 Secret（强制 `https://`），外部 S3 时回退到 `backupStorage.endpoint`。

虚拟机（Velero）备份同样存放在 `cozy-backups` 存储桶的 `velero/` 前缀下。`backupstrategy-controller` Chart（`packages/system/backupstrategy-controller/templates/velero-bsl.yaml`）会生成一个名为 `cozy-default` 的 `BackupStorageLocation`，其端点、存储桶和区域均来自与 Strategy CR 及投射器相同的 `backupStorage` 配置块。

### FoundationDB 注意事项

策略 CR `cozy-default-foundationdb` 虽已随 Chart 提供，但目前**尚未**绑定到 `cozy-default`。恢复操作需要在 `cozy-foundationdb-operator` Deployment 内部运行 `fdbrestore`，而该 Deployment 尚未挂载 `cozy-backups-creds`。在更新 operator Deployment 挂载该投射 Secret 之前，FDB 的平台默认恢复会静默失败——目前有此需求的管理员应继续为每个应用单独使用 `Bucket` 配合自定义 `BackupClass`，或自行将凭据文件挂载进 operator Deployment。

**清理陷阱（僵尸 `backup_agent`）。** 与 CNPG/MariaDB/Altinity（一次性 operator 侧 Backup CR）不同，FoundationDB 驱动会创建一个 `apps.foundationdb.org/FoundationDBBackup` CR，该 CR 会驱动一个**长期运行**的 `backup_agent` Deployment 持续向 S3 写入数据流。删除 Cozystack `Backup`（例如通过保留策略清理）**不会**停止该 Deployment——agent 会一直持续写入，直到下一个 BackupJob 调用 `stopOtherFoundationDBBackups` 将其替换、管理员执行 `examples/backups/foundationdb/cleanup.sh`，或手动删除 operator 侧的 CR。如果租户删除了其最后一个 Cozystack Backup 且不再提交新的 BackupJob，agent Pod 会无限期运行并持续累积 S3 PUT 请求。这是当前的有意设计（驱动目前没有在删除 Cozystack Backup 时停止 operator 侧 CR 的 RBAC 权限），但管理员应充分了解这一行为。

## Postgres 与 MariaDB：恢复到副本后应用密码会在短时间内收敛

托管 Postgres 已不再接受明文 `users.<name>.password`；所有应用用户密码均由 Chart 生成到 `<release>-credentials` 中并仅从该 Secret 读取。因此 CNPG 备份快照中不再携带密码——这是有意设计，因为过去包含密码的快照正是租户密码以明文留存的唯一位置。

**升级前的历史残留——此改动仅面向未来，不具追溯性。** 移除明文字段只会清理新渲染的清单和新创建的快照，不会重写此前生成的副本，且升级会保留线上密码（Chart 通过 `lookup` 读取现有的 `<release>-credentials`），因此旧副本仍可能暴露*当前*凭据。有两处位置可能保留了旧密码：升级前创建的 Postgres `Backup` 对象在 `app.spec.users` 仍带有明文 `password` 时对其做了快照，导致其 `status.underlyingResources` 中留存了明文密码——任何在该命名空间拥有 `get backups` 权限的租户都可读取该字段（参见下文关于 `underlyingResources` 的警告）；此外，升级前每一个 `<release>-init-script` 的 Helm 历史版本都在清单中渲染了 `ALTER ROLE … WITH PASSWORD '<literal>'`，并在 `MaxHistory` 个版本内持续保留。系统不提供带内密码轮换来使已暴露的值失效（有意未添加基于 Chart 的轮换——Chart 渲染的 Secret 无法吊销已泄漏凭据；轮换能力正重构为独立控制器，见 [cozystack/community#72](https://github.com/cozystack/community/pull/72)）。备份策略控制器每次 Leader 启动时都会从所有 CNPG `Backup` 快照中清除 `users.*.password`，因此第一处残留会在升级后于集群内自动清理（包括滚动升级期间由旧版本副本写入的 `Backup`），启动日志中的 `legacy snapshot password scrub finished` 会报告清理数量。但这无法触及集群外部已导出的副本（如 apiserver 审计日志、etcd 备份或 `Backup` 资源的对象级导出），旧的 init-script Secret 也会一直留在 Helm 历史中直到被 `MaxHistory` 淘汰。因此，升级后请将任何曾经通过 `users.<name>.password` 设置过的密码视为已暴露，直至完成轮换。

这对**恢复到副本**（恢复到不同名称的目标实例）会产生如下影响：恢复后的数据库保留了源角色及其源密码哈希，但目标 Chart 会向目标的 `<release>-credentials` 生成全新的随机密码，且在恢复目标应用的 `bootstrap.enabled` 仍处于开启状态时，负责调谐角色的 init-job 会被跳过。恢复驱动会在恢复健康后自动清除 `bootstrap.enabled`，使下一次 HelmRelease 调谐运行 init-job，对 `spec.users` 中的每个条目执行 `ALTER ROLE … WITH PASSWORD`，从而将恢复后的角色密码收敛为目标 Secret 中的值。因此收敛是自动的但并非瞬时完成：在 RestoreJob 变为 `Succeeded` 到 init-job 执行完毕之间的短暂窗口内，`<target>-credentials` 中公布的密码尚与恢复后的角色不匹配，读取该 Secret 的客户端暂时无法以应用用户身份登录。在 bootstrap 仍处于开启状态期间，Chart 会为该 Secret 打上 `postgres.cozystack.io/credentials-pending: "true"` 标记，并在 NOTES 中输出相同提示，避免调用方在恢复中途将公布的密码误认为已可用；待驱动清除 bootstrap 后两者会自动清除。整个过程中数据完好无损，且始终可以通过 CNPG 超级用户访问。执行恢复到副本后，请等待应用登录成功，切勿在 RestoreJob 刚变为 Succeeded 时就假定公布密码已立即生效。驱动是通过向 Postgres 应用自身的 spec 写回变更来清除 `bootstrap.enabled` 的，因此如果 GitOps 源（Argo CD、Flux、Terraform）对该应用固定配置了 `bootstrap.enabled: true`，下一次 apply 会还原该清除操作并导致副本凭据永远无法收敛——请在收敛完成前将恢复的应用排除出 GitOps 源，或直接在源中清除 `bootstrap.enabled`。如果驱动根本无法清除该标志（例如应用在恢复中途被删除或重命名），RestoreJob 会在超时后以原因 `BootstrapDisableFailed` 失败，而不会毫无信号地永远停留在 `Running` 状态。就地恢复不受此影响：release 会保留原有的 `<release>-credentials`，其密码与恢复出来的角色天然一致。一次性迁移提示：在引入自动清除机制之前的旧版本中恢复到副本的应用，可能仍处于 `bootstrap.enabled` 开启、init-job 被永久跳过的状态；驱动仅会为自己完整驱动的恢复清除该标志，绝不会回溯处理此前已完成的恢复，因此此类应用需要手动清除一次 `bootstrap.enabled` 才能完成凭据收敛。

Postgres 恢复（无论就地恢复还是恢复到副本）后的数据库与用户行为：驱动会将应用的 `spec.databases` 和 `spec.users` 设置为创建 Backup 时记录的快照状态，而实际恢复过程会继续重放该时间点之后的 WAL（未指定 `recoveryTime` 时重放至归档末尾），因此恢复后的集群可能包含快照中未列出的数据库和用户。恢复后的首次 init-job 运行时，对于由 Chart 管理但恢复后 spec 中未声明的数据库，Chart 会将其释放而非删除：数据原样保留，该数据库及其 `<db>_admin` 和 `<db>_readonly` 角色会移除 `managed by helm` 注释，此后 Chart 不再对其进行授权或删除；若要重新纳管，只需将其加入 `databases` 即可。用户则不会被释放：任何恢复出来但未在恢复后 spec 中声明的用户（包括恢复到副本时目标未声明的源用户）都会在该次运行中被删除，仍以该用户登录的客户端将失去登录权限。该用户拥有的所有对象都会重新归属到 `cozystack:orphaned`——一个无法登录且 Chart 不授予任何权限的角色。其拥有的函数会被切换为 `SECURITY INVOKER`，在 PostgreSQL 15 及更高版本上其视图也会切换为 `security_invoker`。物化视图、规则以及 PostgreSQL 13 或 14 上的视图不支持该切换，将继续以 `cozystack:orphaned` 的权限读取。原用户的权限授予和角色成员关系不会继承，因此这些视图或函数可能会失去原先通过它们获得的访问权限。若要保留该用户，请在 `users` 中声明它，Chart 随后会在 `<release>-credentials` 中为其生成新密码。

**旧版本重新归属的对象保持原状。** 在此改动之前，Chart 会将被删除用户或角色的对象重新归属给 `postgres` 超级用户，升级不会自动迁移这些对象。升级后，请在每个数据库中运行以下查询：它会列出系统目录和扩展之外由 `postgres` 拥有的关系和例程（排除归属于列、会随表一同迁移的序列）。其中只有 `auto_grant_schema_privileges()` 事件触发器函数归 Chart 自身所有，其余均来自租户角色或手动创建。请使用对应的 `ALTER TABLE`、`ALTER VIEW`、`ALTER ROUTINE` 或其他 `ALTER … OWNER TO "cozystack:orphaned"` 将租户角色创建的对象移交给 `cozystack:orphaned`；下一次 init-job 运行时会按上述规则切换其函数以及（在 PostgreSQL 15+ 上）其视图。请优先处理带有 `security_definer` 的记录，以及视图、物化视图和带有规则的表，因为它们会以所有者权限执行：

```sql
SELECT c.oid::regclass::text AS object, NULL::boolean AS security_definer FROM pg_class c
WHERE c.relowner = 'postgres'::regrole AND c.relkind NOT IN ('i', 'I', 't')
  AND c.relnamespace NOT IN ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
  AND NOT EXISTS (SELECT FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid
    AND (d.deptype = 'e' OR (c.relkind = 'S' AND d.refclassid = 'pg_class'::regclass AND d.deptype IN ('a', 'i'))))
UNION ALL
SELECT p.oid::regprocedure::text, p.prosecdef FROM pg_proc p
WHERE p.proowner = 'postgres'::regrole
  AND p.pronamespace NOT IN ('pg_catalog'::regnamespace, 'information_schema'::regnamespace)
  AND NOT EXISTS (SELECT FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e');
```

MariaDB 在备份阶段就规避了同类问题：驱动会在创建的每个 operator `Backup` 上设置 `ignoreGlobalPriv`，从而将保存所有用户密码哈希（含 `root`）的授权表 `mysql.global_priv` 排除出逻辑导出之外，因此恢复到副本绝不会覆盖目标实例中由 Chart 托管的用户。同一排除机制也带来了一项限制，且适用于所有恢复（不仅是恢复到副本）：由于备份中不包含授权表，恢复时只会重建 Cozystack 通过 `User` CR（即 Chart 的 `users` 映射）声明的账号——任何带外直接在 MySQL 中创建而非通过 `users` 声明的账号都不在备份中，恢复虽会还原其数据和 `mysql.db` 权限，但不会还原该账号本身，在手动重建账号前登录会失败。Cozystack 正是将 `User` CR 视为账号的唯一事实来源，从而无需依赖授权表，因此请始终通过 `users` 管理账号而非手动创建。这对 `root` 尤为重要，因为 operator 仅在初始化 datadir 时通过 `rootPasswordSecretKeyRef` 写入一次 `root` 密码，事后无法自动修复；将源授权表排除出导出正是目标公布 `root` 密码在恢复后依然保持正确的保障。这是一项**备份侧**修复，仅对本版本及之后采集的备份生效。若从**早于**此改动的备份恢复，仍会重放源端的 `mysql.global_priv` 并以源端哈希覆盖目标的应用用户和 `root`；恢复此类旧备份后，请将目标公布的凭据视为不可靠并进行重置——应用用户会在下一次通过 `User` CR 调谐时收敛，但 `root` 必须带外重置（在恢复后的服务器上执行 `ALTER USER 'root' … IDENTIFIED BY …`），因为 operator 仅在初始化 datadir 时应用 `rootPasswordSecretKeyRef`。这种一次性写入机制也使得 Secret 本身变得至关重要：`root` 密码仅保存在 `<release>-credentials` 中，values 里不再留有明文逃生通道，如果该 Secret 在引导后丢失（如租户误删或部分 Velero 恢复未包含它），公布的 `root` 密码就会与线上服务器分叉且没有带内手段可调谐一致；请务必将该 Secret 与数据一同备份，若丢失则带外重置 `root`。

## ClickHouse：选择使用系统存储桶

`clickhouse-backup` sidecar 运行在 ClickHouse Pod 内部，因此其 S3 凭据由 Helm Chart 负责注入。仍在使用旧版 `backup.s3*` 配置值的现有租户可继续正常运行。若要将 release 切换至平台存储桶，请设置：

```yaml
backup:
  enabled: true
  useSystemBucket: true
```

当 `useSystemBucket: true` 时：

- Chart 不再渲染 `<release>-backup-s3` Secret。
- sidecar 直接使用平台投射的 `cozy-backups-creds`。
- `S3_PATH` 自动设为 `<namespace>/<release>`，确保两个使用相同 ClickHouse release 名称的租户永不共享前缀。

此模式下将忽略 `s3Region`、`s3Bucket`、`endpoint`、`s3AccessKey`、`s3SecretKey` 和 `s3CredentialsSecret`。

## MongoDB：备份存储

MongoDB 支持两种存储流程。默认情况下，S3 目标定义在应用 CR 上，由租户自行提供凭据；或者租户也可以选择使用平台系统存储桶，由驱动在备份时将存储配置注入到运行中的集群。

### 默认流程：应用自行管理备份存储

只要 `PerconaServerMongoDB` 集群设置了 `spec.backup.enabled: true`，Percona psmdb operator 就会运行 percona-backup-mongodb（pbm）代理（启动代理本身并不要求已声明存储），并在集群上声明了引用的存储名称后响应 `PerconaServerMongoDBBackup`。在默认流程中，MongoDB 应用需要**主动开启备份**并在自身 Chart 配置值中指定存储桶：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: MongoDB
metadata:
  name: orders-db
spec:
  backup:
    enabled: true
    destinationPath: "s3://<bucket>/orders-db/"
    endpointURL: "https://seaweedfs-s3.tenant-root:8333"
    insecureSkipTLSVerify: true   # self-signed in-cluster seaweedfs; psmdb s3 storage has no CA-bundle field
    s3AccessKey: "<key>"
    s3SecretKey: "<secret>"
```

Chart 会将该存储声明为 `s3-storage`，`cozy-default-mongodb` 策略也引用该名称（`storageName: s3-storage`、`type: logical`）。驱动随后在 operator 的存储配置之上通过统一的 `BackupJob` / `RestoreJob` / `Plan` 接口执行按需备份与恢复——并补齐了原始定时任务 / `mongodump` 路径所不具备的“恢复到不同名称实例”（通过 `PerconaServerMongoDBRestore.spec.backupSource`）和时间点恢复能力。如果目标集群未启用备份，驱动会在 BackupJob / RestoreJob 上明确报告 `Ready=False` 前置条件失败，而不会一直挂起直至超时。

执行恢复到副本时，operator 会从**源**备份所在的存储桶和端点读取导出文件。仅当目标集群声明的存储指向同一个存储桶时（两者共享同一存储桶的常见场景），驱动才会将恢复重指向**目标**集群自身的 S3 凭据，因为在灾备场景下源 release 的 Secret 可能已随源实例销毁；而使用系统存储桶的源备份则保留投射的 `cozy-backups-creds` 引用（该凭据的生命周期长于源应用）。如果目标集群的所有存储都指向另一个不同的存储桶，驱动不会替换凭据：恢复任务会保留源 Secret 引用并停留在 `Ready=False RestoreCredentialsMissing`（明确指出缺少的 Secret 名称），直到该 Secret 出现在恢复命名空间中，从而避免跨存储桶恢复使用错误存储桶的凭据。按提示名称重新创建源 release 的 `-s3-creds` Secret 即可继续恢复。

Cozystack 仓库的 [`examples/backups/mongodb/`](https://github.com/cozystack/cozystack/tree/main/examples/backups/mongodb) 目录提供了一个完整的脚本化示例（写入标记文档、备份、恢复到副本、验证往返一致性且保持源库不动），可通过 `run-all.sh` 运行。

### 选择使用系统存储桶

与 ClickHouse 的 sidecar 不同，PBM 将存储桶、端点和前缀作为静态字段写在 `PerconaServerMongoDB` CR 上，而平台存储桶名称直到 BackupJob 执行时才可知——因此 Chart 无法提前渲染这些字段。相反，由 `cozy-default-mongodb` 驱动将其注入到运行中的集群。若要无需提供 S3 凭据即可备份至平台存储桶，请设置：

```yaml
backup:
  enabled: true
  useSystemBucket: true
```

当 `useSystemBucket: true` 时：

- Chart 不再渲染 `<release>-s3-creds` Secret，且不在 `PerconaServerMongoDB` 上设置 `spec.backup.storages`、`spec.backup.tasks` 和 `spec.backup.pitr`。
- 每次执行 BackupJob 时，驱动都会使用自己的 field manager 通过 SSA 将策略坐标（来自平台系统存储桶的存储桶名/端点、`credentialsSecret: cozy-backups-creds`、前缀 `<namespace>/<application>`）注入为 `s3-storage` 条目，因此 Flux 重新渲染不会将其覆盖，且后续坐标变更会在下一次备份时生效而不会固定在首次值。在 operator 报告已将该 `spec.backup` 推送到 pbm 自身配置（`status.observedGeneration` 追平集群 generation 且 `PBMReady` 条件为 `True`）之前，备份不会启动：pbm 始终按其上次加载的配置写入而非直接读取 spec，若在推送完成前启动备份，数据会落到旧坐标而 `Backup` 记录的却是新坐标。等待期间任务会保持在 `Ready=False PerconaServerMongoDBPBMConfigPending`，若 operator 始终未能就绪则在备份超时时失败。
- 注入操作会等待 release 实际完成该标志的渲染。应用的 `backup.useSystemBucket` 是期望值（写入后立即可读为 `true`，早于 helm-controller 渲染新版本），而上一次渲染留下的租户自有存储、定时任务和 PITR 流仍保留在 `PerconaServerMongoDB` 上，直到新版本渲染完成。只要集群仍携带 `spec.backup.tasks` 或 `spec.backup.pitr`，驱动就不会执行注入，而是将 BackupJob 阻塞在 `Ready=False`（`PerconaServerMongoDBLegacyRender`）并在备份超时时失败；因此卡在旧版本上的 release 绝不会意外把每晚导出和 oplog 重定向进共享存储桶。将 `useSystemBucket: true` 与 `enabled: false` 同时设置会在 Chart 渲染时被拒绝；schema 中同样带有 `x-kubernetes-validations` 规则，但聚合 apiserver 尚未对其进行求值（[#2657](https://github.com/cozystack/cozystack/issues/2657)），因此在此之前由渲染时拒绝来拦截，卡在该配置上的 release 会表现为失败的 HelmRelease，而非发生错误重定向的备份。

此模式下将忽略 `destinationPath`、`endpointURL`、`insecureSkipTLSVerify`、`s3AccessKey` 和 `s3SecretKey`。

由于 Chart 移除了 `spec.backup.tasks` 和 `spec.backup.pitr`，psmdb operator 自身的定时备份和 oplog PITR 在此流程中**不会**运行——`backup.schedule` 和 `backup.retentionPolicy` 虽为默认流程保留在 schema 中，但在此处不起作用，下文所述的 `recoveryTime` PITR 恢复也不可用。请改为针对 `cozy-default` 创建 `backups.cozystack.io/Plan` 来执行定时备份。**在运行中的应用上切换此开关**会移除应用原有的存储、定时任务和 PITR，因此原本正在执行定时备份 + PITR 的 release 在切换后会暂停备份，直至由 `Plan` 接管。

移除 `spec.backup.tasks` 也会一并移除其携带的 psmdb `keep` 保留策略，因此在此流程中**由驱动直接接管归档生命周期**，方式与 Rabbitmq / Redis 驱动一致（按需创建的 `PerconaServerMongoDBBackup` 不受 psmdb 任务保留策略管理）。驱动会在指向平台坐标存储（注入后从运行集群回读的策略存储桶和 `credentialsSecret`；若策略缺少 `s3` 块或存储指向别处，任务会阻塞在 `Ready=False` 而不生成无主导出）的每个备份上打上 operator 的 `percona.com/delete-backup` finalizer；删除 Cozystack `Backup`（目前手动删除，后续由平台保留策略自动删除）会删除对应的 `PerconaServerMongoDBBackup` CR，该 CR 的 finalizer 会在 `Backup` 释放前从共享存储桶中删除 pbm 对象，从而通过删除 `Backup` 对象回收 `cozy-backups` 空间。旧版流程备份写入租户自有存储桶，仍保持原有的不干预契约（生命周期由租户 / operator 管理，删除 `Backup` 不删除对象）。注意，上述清理仅在删除 `Backup` 时触发：与自带 `retentionPolicy` 由引擎自动修剪的 CNPG 不同，MongoDB 在此流程下没有引擎侧定时修剪，因此控制 `cozy-backups` 空间占用依赖于 `Plan` 的保留策略实际删除旧 `Backup` 对象。**目前 `Plan` 尚未提供保留策略字段**（`PlanSpec` 仅含 `applicationRef`、`backupClassName` 和 `schedule`），因此当前按晚执行的 `useSystemBucket` Plan 会使共享存储桶无限增长——应用上的 `schedule` 和 `retentionPolicy` 在此不起作用（参见[选择使用系统存储桶](#选择使用系统存储桶)），平台级保留策略正在 [`BackupRetentionPolicy` 设计（#4192）](https://github.com/cozystack/cozystack/pull/4192)中跟踪，孤立 `Backup` / S3 数据的销毁 GC 在 [#3966](https://github.com/cozystack/cozystack/issues/3966) 中跟踪。在这些特性落地前，请通过对象存储上的 S3 生命周期策略控制 `cozy-backups` 大小。有两种情况会直接释放 `Backup` 而不等待对象清理完成，以免卡住的清理把命名空间长期锁在 `Terminating` 状态：命名空间正在终止（此时 operator 的删除备份步骤无法运行），或对象带有 `backups.cozystack.io/skip-artifact-cleanup: "true"` 注解。在这两种情况下，驱动都会移除自身 finalizer，将对象留给存储桶生命周期策略回收。但在正常存活的命名空间中遇到 operator 宕机或存储不可达时**不会**自动释放——`Backup` 会保持 `Terminating` 作为明确信号，直到 operator 恢复或你手动添加该注解强制释放。

在此流程中，已经开始流式传输的导出不会因 30 分钟备份超时而被取消（真实数据集经常超过 30 分钟，且中途删除 CR 会导致清理半成品），但也不会无限制挂起：在 `running` 状态持续 24 小时后，`BackupJob` 会失败并输出带有 `PerconaServerMongoDBBackup` 名称的 `BackupAbandoned` 警告，同时保留该 CR。如果该导出稍后完成，其归档仅可通过该 CR 访问；删除该 CR 即可清理归档。

**退出系统存储桶模式**（将 `useSystemBucket` 从 `true` 改回 `false`）不会自动反向清理：驱动会停止注入，但其此前使用自有 field manager（`cozystack-psmdb-backup-driver`）应用到运行中 `PerconaServerMongoDB` 的 `s3-storage` 条目仍会保留——Chart 不拥有该条目，因此不会清理它。当 `backup.enabled=false` 时该条目处于休眠状态；若要将 release 彻底切回旧版流程，请先手动从 `PerconaServerMongoDB` 中删除该存储条目，再重新声明租户自己的 `backup.*` S3 参数。在移除该条目之前，针对该 release 的新 `BackupJob` 会被拒绝而不会生成写入平台存储桶的无主备份：驱动会通过 `credentialsSecret` 识别出残留的注入条目，并将任务阻塞在 `Ready=False`（`PerconaServerMongoDBStorageStale`）同时给出手动清理步骤，直至备份超时失败。在切换开关时已经开始流式传输的备份不受影响——其归属流程已由对应 operator CR 上的 finalizer 固定。

### 时间点恢复（MongoDB）

psmdb 会在两次逻辑备份之间记录 oplog 流。MongoDB `RestoreJob` 通过 `spec.options.recoveryTime` 恢复到指定时间点——选项名称和 RFC3339 格式均与 Postgres/CNPG 驱动完全一致：

```yaml
spec:
  options:
    recoveryTime: "2026-08-05T12:34:56Z"   # RFC3339 (UTC), same as the CNPG driver
```

驱动会在内部将 `recoveryTime` 转换为 psmdb 的 oplog 目标。与 CNPG 不同（CNPG 在 `recoveryTime` 为空时会重放 WAL 至最新归档点），此处 `recoveryTime` 留空会直接按拍摄时刻恢复备份快照——psmdb 逻辑备份本身即是一致性时间点，因此“直接恢复此备份”是最安全的默认行为。`spec.options.restoreTimeoutSeconds` 限制驱动等待 operator 完成恢复的最长时间（默认 30 分钟），与 CNPG 选项保持一致。`spec.options` 中任何无法识别的键（例如拼写错误的 `recoverytime`）会被忽略，并在 RestoreJob 上产生 `UnknownRestoreOption` Warning 事件，而不会静默丢弃。

## 查看默认配置

```bash
kubectl get backupclasses
kubectl get backupclass cozy-default -o yaml
kubectl -n tenant-root get bucket cozy-backups
kubectl -n tenant-root get secret bucket-cozy-backups-system-credentials
kubectl -n cozy-velero get backupstoragelocation cozy-default
```

该存储桶位于 `tenant-root`，通过 `apps.cozystack.io/Bucket` CR 预置。系统托管的凭据 Secret 绝不会离开该命名空间。`backupstrategy-controller` 会在每次 BackupJob 或 RestoreJob 运行前以 `cozy-backups-creds` 的名称向租户命名空间投射一份副本，并每分钟刷新一次 `cozy-velero`（以及 `backupStorage.systemNamespaces` 中列出的其他命名空间）中的同名 Secret。投射出的 Secret 同时包含多种键格式，使各驱动能在同一处获取所需字段：

| 键 | 消费方 |
|-----------------------------------------------|-------------------------------------------|
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | CNPG、MariaDB、Etcd、RabbitMQ、Redis |
| `accessKey` / `secretKey`（以及 `bucketName`、`endpoint`、`region`） | ClickHouse sidecar |
| `cloud` | Velero（AWS 凭据文件格式） |
| `blob_credentials.json` | FoundationDB backup_agent |

Redis 导出 Job 还会通过 `secretKeyRef` 额外读取 `endpoint`、`bucketName` 和 `region` 键（与 `AWS_*` 一并读取），与 ClickHouse sidecar 消费的字段集合相同。

该导出 Job 还需连接 Redis 应用自身的 Sentinel 和主节点，这与上述 S3 端点属于独立的 TLS 链路。当 `Redis` 应用启用 `tls.enabled` 时，operator 会将两者切换为纯 TLS 监听并在 `redis-<app>.ca-cert` 发布 CA；导出 Job 以可选方式挂载该 Secret，且仅当其中存在 `ca.crt` 时才使用 `--tls --cacert` 连接，因此不影响明文（非 TLS）应用。这覆盖了默认的 `tls.authClients: no` 模式。备份目前不支持双向 TLS（`authClients: yes`）——该模式需要由 release CA 签发的客户端证书，而平台目前不签发此类证书。

### 启动引导窗口

在全新集群安装时，Velero `BackupStorageLocation` `cozy-default` 会在凭据投射器首次将 `cozy-backups-creds` 复制到 `cozy-velero` 之前渲染出来。在投射器完成首轮同步前，BSL 会报告 `Unavailable`（投射器在 `backupstrategy-controller` 获取 Leader 后立即执行首轮同步——实际上在 Pod 变为 Ready 后片刻即完成，通常在 `helm install` 返回后数十秒内，而非数分钟）。在此窗口期内，Velero 会拒绝针对 `storageLocation: cozy-default` 的新 `Backup` 和 `Restore` 请求。请据此规划虚拟机备份自动化流程，或在提交备份前等待 BSL 就绪：`kubectl -n cozy-velero wait backupstoragelocation cozy-default --for=jsonpath='{.status.phase}'=Available --timeout=5m`。

**关于控制器重启的说明。** 每次 `backupstrategy-controller` Pod 重启、投射器重放首轮同步时，BSL 会短暂闪烁为 `Unavailable`。该窗口极短（几秒钟），但对 BSL 可用性配置了告警的运维人员应在控制器发生 `kube_pod_container_status_restarts_total{container=backupstrategy-controller}` 事件期间抑制告警，或使用大于投射器周期（60 秒）的评估窗口。

### `cozy-default` 存储桶引导过程

`cozy-default` 在 `tenant-root` 中附带一个 `apps.cozystack.io/Bucket cozy-backups` CR，由 bucket-application Chart 将其转为 `BucketClaim`；随后 COSI 驱动分配真实的 S3 存储桶名称（`bucket-<claim-UID>`，无法预先推算）并写入 BucketClaim 的 `.status.bucketName`。所有策略模板和 Velero BSL 都通过 Helm `lookup` 读取该 BucketClaim 中的真实存储桶名。在全新安装时，BucketClaim 需要经过一个调谐周期才会填充其 status——在此之前，策略模板会渲染为空，集群中仅存在 `Bucket` CR 和 `BackupClass`。

**跳过渲染不会在下一次常规调谐时自行修复。** helm-controller 仅在 Chart 或 values 发生变化时才重新渲染 release；针对健康 release 的周期调谐是空操作，且 operator 生成的 HelmRelease 默认关闭了漂移检测。因此，在安装时触发竞态的集群会永久保持 `BackupClass cozy-default` 存在但**没有任何** `Strategy` CR 和 Velero BSL 的状态——这还会导致 v1.6.0 etcd 迁移中的纳管前快照 fail-close 失败。

同样的竞态还存在于更早一个 release，即所有组件共同依赖的 Secret：`bucket-cozy-backups-system-credentials` 由 `bucket-cozy-backups-system` release 在 `lookup` COSI Secret 后渲染，若该 `lookup` 为空也会永久跳过。缺少该 Secret 时，凭据投射器完全没有数据源，导致任何策略、Velero 以及 v1.6.0 etcd 迁移都无法解析——甚至门控逻辑也无法从中读取存储桶名。

为此，系统由控制器的默认对象门控（`backupStorage.reconcileDefaultObjects`，默认开启）按顺序驱动收敛修复。只要凭据 Secret 不存在或缺少存储桶名，门控就会在**存储桶**的 `bucket-<name>-system` HelmRelease 上打上 `reconcile.fluxcd.io/forceAt` + `requestedAt` 注解。待存储桶名成功解析后，它会检查 `cozy-default` 路由到的所有对象是否全部存在，并对 **`backupstrategy-controller`** HelmRelease 打上同样的一对注解，强制触发真正重新执行 `lookup` 的 Helm 升级。两者各自独立限流（每 5 分钟最多强制触发一次），互不阻塞。通常在存储桶就绪后一两分钟内即可生成全部对象。

每个默认 `Strategy` CR 还会等待自身的 CRD 就绪。Chart 在同一个 release 中以模板形式附带了 `strategy.backups.cozystack.io` CRD，而 Helm 在应用任何对象前都会先解析所有对象的 Kind，因此若在 apiserver 尚未提供对应 CRD 时就渲染 CR，整个 release（连同 CRD 在内）都会失败。因此每个策略模板仅在对应 CRD 达到 `Established` 后才会渲染。这会使首次安装（包括预先已知存储桶名的外部 S3 安装）以及首次引入新策略 Kind 的升级在第一轮渲染时暂不生成 CR：该版本先创建 CRD，再由上述门控触发的强制升级渲染出 CR。

门控不会强制触发已挂起的 HelmRelease——在 `spec.suspend` 为 true 时 helm-controller 会忽略上述注解，因此门控会记录跳过日志且不增加强制计数。处于挂起状态（`cozyhr suspend`）的 release 在恢复之前不会被修复。

可通过以下命令观察门控日志：

```bash
kubectl -n cozy-backup-controller logs deploy/backupstrategy-controller | grep default-objects-gate
```

#### 受影响集群的手动恢复

仅在运行不含该门控的版本（或设置了 `reconcileDefaultObjects: false`）的集群上需要执行。单纯执行 `flux reconcile helmrelease` **毫无作用**——它不会重新渲染。必须同时打上**两个**注解以触发强制升级：`forceAt` 促使 helm-controller 执行真正的 Helm 升级，且必须与 `requestedAt` 一起使用才会生效。

首先确认存储桶名确实已可解析——在此之前强制升级只会重复同样的空 `lookup`：

```bash
kubectl -n tenant-root get bucketclaim bucket-cozy-backups -o jsonpath='{.status.bucketName}'
```

然后按**以下顺序**强制触发两个 release：

```bash
# 1. The credentials Secret. It is rendered by the -system release, not by
#    bucket-cozy-backups — easy to miss, and the projector (hence every
#    strategy and Velero) has no source without it.
ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
kubectl -n tenant-root annotate helmrelease bucket-cozy-backups-system \
  reconcile.fluxcd.io/forceAt="$ts" reconcile.fluxcd.io/requestedAt="$ts" --overwrite
kubectl -n tenant-root get secret bucket-cozy-backups-system-credentials

# 2. The Strategy CRs and the Velero BSL.
ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
kubectl -n cozy-backup-controller annotate helmrelease backupstrategy-controller \
  reconcile.fluxcd.io/forceAt="$ts" reconcile.fluxcd.io/requestedAt="$ts" --overwrite
kubectl get $(kubectl get crd -o name | grep strategy.backups.cozystack.io) 2>/dev/null
kubectl -n cozy-velero get backupstoragelocation cozy-default
```

这两处竞态是嵌套的：第 2 步的 `lookup` 读取 BucketClaim status，但投射器（以及 v1.6.0 etcd 迁移）依赖第 1 步的 Secret，因此两者皆缺失的集群必须依次执行两步。

### 可观测性

凭据投射器暴露了两个带 `namespace` 标签（失败计数器另带 `reason` 标签）的 Prometheus 计数器：

- `cozystack_backup_credentials_projection_successes_total`
- `cozystack_backup_credentials_projection_failures_total`

可对 `rate(cozystack_backup_credentials_projection_failures_total[5m]) > 0` 或 `absent_over_time(cozystack_backup_credentials_projection_successes_total[10m])` 配置告警，无需抓取日志即可及时发现过期的 BSL 凭据或格式错误的源 Secret。

默认对象门控另暴露三个指标：

- `cozystack_backup_default_objects_missing{backupclass="cozy-default"}` ——平台默认备份所依赖对象（凭据 Secret、`cozy-default` 路由到的 Strategy CR、Velero BSL）中缺失的数量。无论 HelmRelease 的 `Ready` 状态如何，只要有对象缺失该值即非零，可捕获 release 状态未能反映的缺失 Strategy CR。建议告警表达式：`min_over_time(cozystack_backup_default_objects_missing[15m]) > 0`。
- `cozystack_backup_default_objects_check_errors_total{backupclass="cozy-default"}` ——因 API 错误（读取源 Secret、BackupClass 或任一路由对象失败）而无法得出结论的检查次数。发生此类错误时有意**不**写入上述 gauge，以防瞬态 API 故障引发指标抖动——这也意味着当该计数器持续上升时，上述 gauge 处于陈旧状态，显示 `0` 并不能证明正常。请将两者联合告警：`min_over_time(cozystack_backup_default_objects_missing[15m]) > 0 or rate(cozystack_backup_default_objects_check_errors_total[15m]) > 0`。
- `cozystack_backup_default_objects_force_reconciles_total{namespace,name}` ——发出的强制 Helm 升级次数，按目标 release（本 Chart 自身或存储桶的 `-system` release）打标签。若该计数器持续递增，说明强制渲染仍未产出预期对象（例如缺少 CRD），这与安装期竞态属于不同问题。挂起的 release 会在 patch 前被跳过且**不**计入此指标，避免暂停的 release 伪装成反复失败的渲染——请改为检索 `skipped forcing a suspended HelmRelease` 日志。

## 管理员覆盖 `cozy-default` 配置

`cozy-default` 由 `backupstrategy-controller` Chart 渲染并由 Flux 的 helm-controller 管理。**直接执行 `kubectl edit backupclass cozy-default` 会在下一次 Helm 调谐时被覆盖**——配套的 `strategy.backups.cozystack.io/*` CR（`cozy-default-cnpg`、`cozy-default-etcd`、`cozy-default-mariadb`、`cozy-default-altinity`、`cozy-default-mongodb`、`cozy-default-foundationdb`、`cozy-default-rabbitmq`、`cozy-default-redis` 以及两个 `cozy-default-velero-*`）亦然。官方支持的覆盖路径是在 `cozystack.cozystack-platform` Package CR 的 **`platform` 组件**下配置 `backupStorage` 代码块：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  components:
    platform:
      values:
        backupStorage:
          provisionBucket: true                    # default; set false for external S3
          bucketName: cozy-backups                  # apps.cozystack.io/Bucket release name
          endpoint: http://seaweedfs-s3.tenant-root.svc.cozy.local:8333
          region: us-east-1
          forcePathStyle: true
          systemSecretName: bucket-cozy-backups-system-credentials
          systemNamespaces:
            - cozy-velero
```

平台 Chart 会将该配置块作为 `components.backupstrategy-controller.values.backupStorage` 转发给子资源 `Package cozystack.backupstrategy-controller`（见 `packages/core/platform/templates/bundles/system.yaml`），随后由 cozystack operator 将其合并到 `backupstrategy-controller` HelmRelease 中以覆盖 Chart 默认值。以下两条看似可行的路径实际**无效**：在 `cozystack.cozystack-platform` Package 上设置 `spec.components.backupstrategy-controller` 会被静默忽略（该 PackageSource 下唯一的组件是 `platform`）；直接 patch 子 `Package cozystack.backupstrategy-controller` 则会在平台 Helm 调谐重新渲染时被还原。

同一 `platform` 组件下的同级 [`backupStrategyController`](/docs/v1.7/operations/configuration/platform-package/) 配置块也会以相同方式转发，用于调整控制器自身参数而非存储桶坐标。运维人员最常用的是 `redisBackupResources`，用于调整 Redis 策略 Pod 的资源配额——恢复过程会将完整数据集加载进临时加载器中，因此大容量 Redis 需要比默认值更高的内存 / 临时存储（loader-not-ready 日志也会指向此处）：

```yaml
spec:
  components:
    platform:
      values:
        backupStrategyController:
          redisBackupResources:
            limits:
              memory: 8Gi
              ephemeral-storage: 32Gi
```

| 参数 | 作用 |
|---|---|
| `provisionBucket` | 控制是否创建集群内 `apps.cozystack.io/Bucket` CR。使用外部 S3 时设为 `false`（参见[禁用平台托管存储桶](#禁用平台托管存储桶)）。 |
| `bucketName` | 两种模式。`provisionBucket: true`（默认）时：作为 Bucket CR 的 Kubernetes 名称及 COSI BucketClaim 的查找键——实际 S3 存储桶名称为 COSI 分配的 UUID（见 `BucketClaim.status.bucketName`）。`provisionBucket: false` 时：**原样作为真实 S3 存储桶名称**写入所有策略 CR 和 Velero BSL。 |
| `namespace` | Bucket CR（及其系统凭据 Secret）所在的命名空间，默认为 `tenant-root`。必须是租户命名空间（`tenant-*`）：Bucket Chart 的 RBAC 辅助模板对任何其他前缀都会使 Helm 渲染失败。 |
| `bucketNameOverride` | 供离线 `helm template` 渲染使用的逃生开关——绕过线上集群的 BucketClaim 查找。生产环境请保持为空。 |
| `endpoint` | **回退** S3 端点。对于自动预置存储桶，策略 CR 和 Velero BSL 会改从 COSI 系统 Secret 派生端点（外部 ACME Ingress，强制 `https://`）；该值仅用于外部 S3（`provisionBucket: false`）和离线渲染。外部 S3 场景下，将其改为 `https://` 会为 MariaDB / FoundationDB 策略开启 TLS（两者依据协议头决定是否启用 TLS）。Redis 导出 Job 不受协议头驱动：投射器只传递裸主机名且脚本无条件补全 `https://`，因此该 Job 始终通过 TLS 连接——请将下文的 `endpointCASecretName` 指向私有 CA 而非依赖协议头，并确保相关 Pod 可访问该 CA。 |
| `endpointCASecretName` | 应用命名空间中可选的 Secret（键为 `ca.crt`），供 Redis Job 信任自签名 S3 端点。默认为空：投射端点始终为 `https://`，平台存储桶的 ACME 证书可直接使用镜像自带的系统 CA 库验证。仅在使用私有 CA 时配置。Job 以可选方式挂载该 Secret（没有任何组件会自动投射它），因此名称拼写错误不会导致 Pod 卡在 `FailedMount`：缺少 `ca.crt` 时会回落至系统 CA 库并在 TLS 握手阶段快速失败并给出清晰报错——不会跳过证书校验（跳过校验仍需显式启用 `insecureSkipTLSVerify`）。 |
| `insecureSkipTLSVerify` | 禁用 Redis Job 的 S3 证书校验（`curl -k`）。默认为 `false` 且仅作为显式开关，绝不作为回退行为——未设置时不受信任的证书端点会 fail-close 失败。建议优先使用 `endpointCASecretName`。 |
| `region` | 下一次调谐时重新投射至 `cozy-backups-creds`。通过环境变量消费 region 的 Chart 生成客户端（目前为 ClickHouse sidecar）需要重启 Pod 才会生效。 |
| `forcePathStyle` | 路径风格寻址；SeaweedFS S3 需要开启，AWS S3 通常不需要。 |
| `systemSecretName` | 由 Bucket 应用生成的人类可读 Secret 名称（或外部 S3 场景下手动预创建的 Secret）。投射器同时也兼容原始 COSI Secret 格式。 |
| `systemNamespaces` | 控制器主动预投射 `cozy-backups-creds` 的命名空间列表（Velero BSL、FDB operator）。租户命名空间则在 BackupJob 调谐期间按需懒投射。 |

当定制需求超出存储坐标范围（例如不同的保留策略、不同的驱动与 Kind 绑定关系或跨区域分流）时，请创建一个唯一名称的**同级 BackupClass**（除 `cozy-default` 外的任意名称）。同级 BackupClass 独立于 Chart 之外，归管理员所有，Flux 不会改动它们。租户只需在其 `BackupJob` 上设置 `backupClassName: <your-class>` 即可选用。

## 通过自定义 BackupClass 调优

默认策略旨在提供均衡的中间值（适用处开启 gzip 压缩；仅在策略本身支持时设置引擎侧保留期，目前包括 CNPG 的 `retentionPolicy: "30d"` 以及两个 Velero 策略的 `ttl: 720h`；其余所有内置策略——包括 MongoDB——均未设置引擎侧保留期，因此在共享存储桶上的归档仅受 S3 生命周期策略或手动删除 `Backup` 约束：`Plan` 仅创建 BackupJob，绝不删除 `Backup`）。如需针对特定租户或工作负载调优，可创建自定义 `BackupClass` 指向相同策略 CR 并调整 `parameters`，或创建新的策略 CR。常见调优项包括：

- **CNPG 策略**：`barmanObjectStore.retentionPolicy`、`data.compression`、`wal.compression`。
- **MariaDB 策略**：`compression`、`maxRetention`、`databases[]`。
- **MongoDB 策略**：`storageName`（指定使用 psmdb 集群上哪个 `spec.backup.storages` 条目）、`type`（`logical`）、`compressionType` / `compressionLevel`，以及用于 `useSystemBucket` 流程、由驱动注入的 `s3` 坐标。默认流程中的 S3 目标则通过 MongoDB release 上的 `backup.*` 值调整（参见 [MongoDB：备份存储](#mongodb备份存储)）。
- **Altinity 策略**：通过 ClickHouse release 上的 `backup.*` 值调优 `clickhouse-backup` sidecar；策略 Pod 本身只是一个轻量 HTTP 客户端。当 S3 端点的证书由私有 CA 而非公共可信 CA 签发时（如 SeaweedFS 集群内 `:8333`），可将 `backup.endpointCA` 指向存放该 CA 证书包的 Secret；Chart 会将其挂载进 sidecar 并通过 `SSL_CERT_DIR` 加入信任库（补充而非替换系统 CA 集合）。
- **FoundationDB 策略**：`snapshotPeriodSeconds`、`agentCount`、`urlParameters[]`。
- **Rabbitmq 策略**：`artifactURITemplate`（`<namespace>/<application>/<backup-name>/definitions.json` 对象键布局）和 Pod `template`（镜像、资源）。该备份通过 management API 导出定义——包含 vhost、用户、权限、队列、交换机、绑定、策略和参数——不含消息载荷，也不支持时间点恢复；如需完整消息数据备份，请改用 Velero 卷快照。**恢复是合并而非重置**：导入定义（`POST /api/definitions`）会创建或更新导出文件中包含的对象而绝不删除现有对象，因此备份之后创建的任何对象在恢复后都会保留，broker 不会回退到备份时刻的精确状态。恢复到副本会将源端用户（含密码哈希）导入目标，因此源凭据在目标上也会变为有效登录凭据。与由引擎管理归档保留的 operator 型策略不同，Rabbitmq 驱动完全拥有其备份对象，并在删除 `Backup` 时通过一个阻塞 `Backup` 删除的一次性 Job 将其从存储桶中删除，因此按保留策略清理的 `Plan` 通常不会累积对象。该删除是**尽力而为（best-effort）**的：当无法在此处执行删除时，系统会释放 `Backup` 而不删除对象（并发出标明遗留对象的 `Warning` 事件），从而避免 `Backup` 或正在销毁的命名空间卡死。明确的放弃条件包括：命名空间正在终止（禁止 `CREATE`）、策略 CR 或投射凭据不可用、渲染的 Job 名称无效，或设置了下述跳过注解。除此之外，真正的删除失败（如对象存储不可达）会使 `Backup` 保持在 `Terminating`（作为可观测的处理信号）并持续重试。若要释放此类卡住的 `Backup`，可为其添加 `backups.cozystack.io/skip-artifact-cleanup: "true"` 注解——清理流程随后会跳过删除并放行 `Backup`，遗留对象可由手动或存储桶生命周期策略回收（`kubectl annotate backup <name> -n <namespace> backups.cozystack.io/skip-artifact-cleanup=true`）。
- **Velero 策略（VMInstance / VMDisk）**：`ttl`、`includedResources[]`、`excludedResources[]`。
- **Etcd 策略**：当前策略仅配置路径，且 `Plan` 尚未提供保留策略字段（见 [#4192](https://github.com/cozystack/cozystack/pull/4192)），因此共享存储桶上的 etcd 快照目前也不会自动修剪。

系统托管的凭据 Secret 是集群内策略访问 `cozy-backups` 的**唯一**途径。切勿在 `BackupClass.parameters` 中硬编码访问密钥——安全模型依赖 Secret 引用，且 `parameters` 会写入租户可读的 `Backup.status.underlyingResources`。

## 禁用平台托管存储桶

如果部署使用外部 S3（未部署 SeaweedFS），请通过上文所述的 `platform` 组件覆盖路径设置 `backupStorage.provisionBucket: false`，并在 `tenant-root` 中手动创建源凭据 Secret（支持扁平键格式：`accessKey` / `secretKey` / `endpoint` / `bucketName`，或原始 COSI `BucketInfo` JSON）。在同一 `backupStorage` 配置块中，同步更新 `endpoint`、`region` **以及 `bucketName`**：在 `provisionBucket: false` 下，各策略和 Velero BSL 会将 `bucketName` 原样作为真实 S3 存储桶名称（不执行 COSI 查找），因此它必须对应外部 S3 上的实际存储桶——仅在 Secret 内部填写 `bucketName` 键是不够的。Velero `BackupStorageLocation` 会自动继承这些值（Chart 从同一个 `backupStorage` 块渲染 BSL），无需单独配置 BSL。请注意，禁用集群默认 BSL 本身（Chart 的 `velero.bslEnabled` 值）**不在** `backupStorage` 覆盖路径范围内——平台 Package 仅转发 `backupStorage` 配置块。

## 从 Chart 托管备份升级的注意事项

> **Postgres 备份现改用 CloudNativePG Barman Cloud 插件，不再使用原生 `spec.backup.barmanObjectStore`。**
>
> Postgres 备份已从已弃用的原生 `barmanObjectStore`（已在 CNPG 1.29 移除）迁移至 [Barman Cloud 插件](https://github.com/cloudnative-pg/plugin-barman-cloud)。原生路径所需的 `barman-cloud-*` 二进制文件在 `keycloak-db` 固定的 `standard` 镜像变体中并不存在；`apps/postgres` 固定的裸（system 风格）标签虽仍附带这些二进制（其故障源于下文所述的 operator/CRD 版本偏差而非缺少二进制），但 system 风格已在上游弃用，因此两者一并迁移到插件。如今 Chart 会在 `cnpg.io/Cluster` 上渲染 `spec.plugins` 并创建一个承载 S3 配置的 `barmancloud.cnpg.io/ObjectStore` CR，而 CNPG 备份驱动在平台流程中也会通过 SSA 应用 `ObjectStore` 并 patch `spec.plugins`（而非 `spec.backup.barmanObjectStore`）；`Backup` / `ScheduledBackup` 使用 `method: plugin`。执行 `helm upgrade` 时，旧版 Chart 托管 Cluster 的 `spec.backup.barmanObjectStore` 会被替换为 `spec.plugins` + `ObjectStore`。这要求 `plugin-barman-cloud` operator 已安装并与 CNPG operator 一同部署在 `cozy-postgres-operator` 中（由 `postgres-operator` Chart 提供），且其 cert-manager 依赖就绪——否则 Cluster 会引用未注册的插件，导致备份与 WAL 归档停滞。
>
> **混合版本窗口：在应用使用新 Chart 重新渲染前，BackupJob 会失败。** 如果在 `Cluster` 仍保留升级前 Chart 的原生 `spec.backup.barmanObjectStore` 时触发 `BackupJob`，CNPG 准入 webhook 会直接拒绝（`Cannot enable a WAL archiver plugin when barmanObjectStore is configured`）——驱动无法在原生配置旁同时挂载 `spec.plugins`。待 Flux 使用新 Chart 重新渲染 Postgres 应用（将 `barmanObjectStore` 替换为 `spec.plugins`）后问题会自动消除，之后重新运行 BackupJob 即可。若仅升级 operator/驱动而不升级应用 Chart，所有 `backup.enabled: true` 的 Postgres 实例将永久停留在失败状态。
>
> **升级后，使用占位符凭据的 Postgres `backup.enabled: true` 不再配置备份。**
>
> v1.5 之前，`packages/apps/postgres/values.yaml` 中 `backup.s3AccessKey` / `backup.s3SecretKey` 的默认值为字面占位符 `"<your-access-key>"` / `"<your-secret-key>"`，导致 Postgres Chart 仍会在 `cnpg.io/Cluster` 上渲染备份块（带着无效凭据，运行时 WAL 归档持续报错）。从 v1.5 起，这些默认值改为空字符串，未修改占位符时 Chart **不再**渲染任何备份配置。依赖这些占位符的旧版 Chart 托管流程租户在 `helm upgrade` 后会看到运行中 `Cluster` 上的 `spec.plugins` 和 `ObjectStore` 被移除。请二选一采取行动：
>
> - **迁移至平台流程（推荐）。** 设置 `backup.useSystemBucket: true`；Chart 会将 `spec.plugins` 留空，CNPG 备份驱动会在首次 BackupJob 时通过 SSA 向运行中的 `Cluster` 应用 `ObjectStore` 并 patch `spec.plugins`，租户无需提供任何密钥。
> - **继续使用旧版 Chart 托管流程。** 提供真实的 `backup.s3AccessKey` / `backup.s3SecretKey`（或预存在的 `backup.s3CredentialsSecret.name`），Chart 会据此渲染 `spec.plugins` + `ObjectStore`。
>
> **伴随此迁移的两项平台级变更（插件运行所必需）：**
>
> - **CloudNativePG operator 升级**（`postgres-operator` Chart）。全集群的小版本 operator 升级，CNPG CRD 同步更新。此次升级还修复了一个潜伏缺陷：此前 operator 镜像版本高于其内嵌 CRD（裁剪了 `status.instanceID.sessionID`），导致 operator 误判实例管理器发生重启，进而使全集群的**每一次**备份均以 `instance manager was restarted during backup` 失败。内嵌 Chart 将 CNPG CRD 作为普通 release 清单（受 `crds.create` 控制）发布，因此常规 `helm upgrade` 会将 CRD 与 operator 一并更新——`helm.sh/resource-policy: keep` 注解仅阻止删除，不阻止更新。历史版本偏差源于 `image.tag` 固定值跑在了内嵌 Chart CRD 之前；该固定值现已移除，除非 HelmRelease 本身被冻结，否则无需带外应用 CRD。
> - **LINSTOR 调度器准入 webhook 不得剥离原生 sidecar 字段。** 旧版 `linstor-scheduler` 扩展器构建（≤ v0.3.5 之前的版本）通过过时的内嵌 Kubernetes API 解码并重编码每个 Pod，从而在全集群范围内剥离了 `initContainers[].restartPolicy`——这会破坏插件可重启 barman sidecar（报错“startupProbe forbidden without restartPolicy=Always”）。平台现已内置修复后的 webhook（`linstor-scheduler` 已更新至上游 Chart 0.3.1 / 扩展器 v0.3.6，不再剥离未知 Pod 字段），因此在最新平台上无需额外操作；只需注意在推出插件时不要将 `linstor-scheduler` Package 滞留在旧版本。
>
> 同样的 `useSystemBucket` 选项也适用于 ClickHouse——参见 [ClickHouse：选择使用系统存储桶](#clickhouse选择使用系统存储桶)。在 ClickHouse 上设置 `useSystemBucket: true` 后，旧版 `<release>-backup` CronJob、凭据 Secret 和备份脚本不再渲染（与平台流程互斥）；请将定时备份迁移为针对 `cozy-default` 的 `backups.cozystack.io/Plan`。

## Tenant 工作流

租户始终只需关心 BackupClass 名称。典型应用清单如下：

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: BackupJob
metadata:
  name: ad-hoc
  namespace: tenant-acme
spec:
  backupClassName: cozy-default
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: orders-db
```

单个应用同一时间只允许执行一次恢复。如果已有另一个未完成的 RestoreJob 正在恢复目标应用，新的 RestoreJob 会在修改任何状态之前以原因 `ConcurrentRestore` 失败，并在消息中指出正在优先执行的任务名称。任务不会排队：请等待该任务结束后，若仍需恢复再创建新的 RestoreJob。已经启动的恢复始终优先；若两个任务均尚未启动，则创建时间更早的优先执行；由于创建时间精度为秒级，同一秒内创建的两个任务按名称字典序较前者优先执行。

## 时间点恢复（PostgreSQL）

`RestoreJob` 可从 `Backup` 恢复 `Postgres` 应用。省略 `spec.options.recoveryTime` 将恢复到 WAL 归档中的最新时间点；指定该字段（RFC3339 格式）则可将数据库恢复到精确时刻——即时间点恢复（PITR）。CNPG barman-cloud 插件会先恢复一个基础备份，再从该备份开始重放归档 WAL：设置了 `recoveryTime` 时重放至该时刻（恢复后的集群反映该时刻状态，之后的写入不存在），未设置时重放至归档末尾。

恢复所基于的基础备份默认为 `Backup` 所指向的那个：驱动会将其 barman 备份 ID 作为 `bootstrap.recovery.recoveryTarget.backupID` 传给 CNPG。存在两种例外情况，此时交由插件自行选择基础备份。第一种是 `recoveryTime` 早于该备份结束时间后 1 秒，该备份无法满足此目标（恢复不得在备份达到一致性前停止），此时插件会选取在 `recoveryTime` 之前或恰好于该时刻结束的最新基础备份。第二种是该 `Backup` 对应的 `cnpg.io/Backup` 已不存在：保留策略（`barmanObjectStore.retentionPolicy`）会将其与对应的基础备份一并删除，因此归档已无法从该备份启动，`RestoreJob` 会记录一条 `BaseBackupGone` 警告事件。但如果是被其他机制（生命周期规则、手动删除）从存储桶移除了基础备份，只要其 `cnpg.io/Backup` 仍存在，驱动仍会固定指向它。插件会在下一次维护周期（每隔 `ObjectStore` 的 `instanceSidecarConfiguration.retentionPolicyIntervalSeconds`，默认 30 分钟，无论是否配置保留策略）删除目录中已不存在对应基础备份的 `cnpg.io/Backup`，但仅由拍摄该备份的同 UID 集群主节点执行。在此之前，从该备份发起的恢复会在目标已被清理后失败，恢复日志中出现 `no backup found with ID`，且重试同样失败；手动删除该 `cnpg.io/Backup`（不会触及对象存储）后，下一次 `RestoreJob` 即可交由插件自行选择。若完全交由插件决定，插件在 `recoveryTime` 为空时总是选取归档中最新的基础备份，不为空时选取 `recoveryTime` 之前结束的最新基础备份——无论 `RestoreJob` 指定的是哪一个 `Backup`、也无论处于哪条时间线；其影响参见[包含多条时间线的归档](#包含多条时间线的归档)。

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: orders-db-pitr
  namespace: tenant-acme
spec:
  backupRef:
    name: orders-db-adhoc            # a completed Backup of the source
  targetApplicationRef:              # omit for a destructive in-place restore
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: orders-db-copy             # a pre-deployed, empty Postgres app
  options:
    recoveryTime: "2026-07-21T09:30:00Z"
```

Cozystack 仓库的 [`examples/backups/postgres/`](https://github.com/cozystack/cozystack/tree/main/examples/backups/postgres) 中提供了完整的脚本化示例（写入标记、记录时间戳、恢复至该时间点并断言存活数据）：`45-restorejob-pitr.yaml`，由 `run-all.sh` 驱动。

### 可恢复时间窗口

`recoveryTime` 必须落在归档可重建的时间窗口内：

- **最早时间**——归档中现存最早基础备份的完成时间。无法恢复到第一个基础备份之前的时刻：WAL 重放必须从基础备份起步，而保留策略（`barmanObjectStore.retentionPolicy`）最终会清理最早的基础备份及其之前的 WAL。目标时间应至少晚于某备份 `status.stoppedAt` 1 秒：`stoppedAt` 被截断到秒级，而插件会将 `recoveryTime` 与 barman 在 `backup.info` 中记录的微秒级结束时间比对，且仅选用结束时间不晚于 `recoveryTime` 的备份。因此等于 `stoppedAt` 的 `recoveryTime` 实际落在该备份结束之前：系统会转而使用更早的备份，若无更早备份则恢复以 `no target backup found` 失败。
- **最晚时间**——已归档到对象存储的 WAL 中所包含的最后一笔事务（commit 或 abort）的时间。它并非最新 WAL 段的时间：按时间目标恢复会在 `recoveryTime` 之后记录的第一笔事务前停止，而日志段切换、检查点或基础备份结束都不是事务。设定在最后一笔已归档事务或之后的 `recoveryTime` 会导致 PostgreSQL 找不到停止点。对于繁忙数据库，最后一笔事务仅落后“当前时间”一个归档延迟；对于静默数据库，它就是最后一次写入的时间，无论 WAL 归档或最新基础备份有多新。一旦源库被删除，该窗口便永久冻结在删除前最后成功送达 S3 的那笔事务上。

**位于最后一笔已归档事务或之后的 `recoveryTime` 无法收敛**：PostgreSQL 会重放所有可用 WAL 却始终找不到目标之后的事务，最终以 `FATAL: recovery ended before configured recovery target was reached` 退出，而 CNPG 会循环重建恢复实例。此类卡死的恢复会在达到恢复超时（`spec.options.restoreTimeoutSeconds`，默认 30 分钟）时被判失败——驱动会在此时读取恢复 Pod 的日志，因此 RestoreJob 不会只报通用超时，而是以 `status.phase: Failed` 结束，条件 `RecoveryConverged=False` 和 `Ready=False` 均带有原因 `RecoveryTargetUnreachable`，并在消息中标明目标时间。驱动有意**不**在首次见到该 FATAL 时就提前判失败：因为一个*可达*的临近当前时间目标在收敛前也常会瞬态触发完全相同的 FATAL（在较慢的归档器上甚至会反复触发），提前中断会误杀本可成功的恢复。如需快速拒绝不可达目标，请调小 `restoreTimeoutSeconds`；否则请选择早于最后一笔已归档事务的时间。若只需要截至最后一次写入的状态，根本无需设置 `recoveryTime`：省略它即会重放整个归档并恢复到该状态。

只要数据库仍在持续写入且 WAL 归档正常，恢复到**极近的时刻**是安全的：覆盖目标的日志段或其后的事务可能尚未上传至对象存储而瞬态触发同一 FATAL，但由于驱动仅在超时时才失败（而非遇到该 FATAL 即失败），恢复流程拥有整个超时窗口等待归档追赶——一旦 WAL 上传完成，下一次重试便会完成提升并使集群恢复健康，从而完成恢复。只有整个超时窗口内都无法到达的目标才会失败：对于已停止写入的数据库，这涵盖其最后一笔事务之后的全部时间点。如果归档严重落后（如 `archive_command` 卡顿或集群过载），临近当前时间的目标甚至可能超出默认的 30 分钟窗口；此时请恢复到可确认后续已有已归档事务的时间点（参见下文查找方法）。

**早于最早基础备份的 `recoveryTime`** 表现则不同：PostgreSQL 无法在所恢复的基础备份之前开始重放，因此恢复永远无法达到一致状态，也不会输出供驱动分类的“recovery ended before …” FATAL。该情况同样会在超时时暴露，但原因为通用的 `RestoreFailed` 而非 `RecoveryTargetUnreachable`。选择至少晚于最早基础备份 `stoppedAt` 1 秒的 `recoveryTime`（见下文）即可避免。

### 查找最早与最晚可恢复时间

CNPG 的 `Cluster.status.firstRecoverabilityPoint` 虽存在于状态 schema 中，但在 barman-cloud 插件下不会可靠填充，因此请改从备份目录中读取窗口。每个已完成的基础备份都在底层 `cnpg.io/Backup` 上记录了其 WAL 范围和时间戳：

```bash
# Completed base backups, oldest first: STOP plus one second is the earliest
# instant that backup alone can restore to; the oldest one bounds the window.
kubectl -n <ns> get backups.postgresql.cnpg.io \
  --sort-by=.status.stoppedAt \
  -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,ID:.status.backupId,START:.status.startedAt,STOP:.status.stoppedAt,BEGINWAL:.status.beginWal,ENDWAL:.status.endWal

# The cozystack Backup points at its underlying cnpg.io/Backup and S3 prefix.
kubectl -n <ns> get backup.backups.cozystack.io <name> -o jsonpath='{.spec.driverMetadata}'
```

上限是已归档 WAL 中最后一条 `COMMIT` 或 `ABORT` 记录的时间戳，集群状态中不会上报此值。可对 `<destinationPath>/<serverName>/wals/` 下的最新日志段使用 `pg_waldump` 倒序检查，直到找到包含此类记录的日志段；对于静默数据库，可能需要向前追溯多个日志段，因为每次段切换和每次基础备份都会新增不含事务的日志段。早于该时间戳的任何 `recoveryTime` 均可达；若要恢复到该最后一笔事务时的状态，直接省略 `recoveryTime` 即可。

### 包含多条时间线的归档

单个 `serverName` 下的 WAL 归档可能包含多条 PostgreSQL 时间线。每次故障切换都会开启新时间线；此外，在恢复后的集群开始归档到全新前缀（`bootstrap.newServerName`）之前执行过的每次就地恢复也会如此——这些旧恢复会将新时间线写回原恢复前缀且往往缺少 `.history` 文件，导致归档中出现并列的兄弟分支而非单一演进脉络。

恢复遵循 PostgreSQL 默认的 `recovery_target_timeline: latest`（CNPG 保持该默认值）：从基础备份所在时间线出发，PostgreSQL 依次查找下一个时间线编号的历史文件，遇到第一个缺失时停止，并以找到的最后一个时间线为目标，仅重放该演进脉络上的日志段。如果没有任何历史文件，则仅重放基础备份自身的时间线。当目标时间线并非源自基础备份（例如一个恰好占用下一编号的兄弟分支历史文件）时，恢复不会回退到其他时间线，而是直接以 `FATAL: requested timeline N is not a child of this server's history`（或 `... is not in this server's history`）中止。这带来两点影响：

- 决定恢复上限的最后一笔已归档事务是该恢复所沿时间线上的最后一笔，而非整个归档中最新的一笔；
- 恢复必须从期望还原分支上的基础备份开始。插件自身的自动选择不考虑时间线（CNPG 未传递 `targetTLI`），因此最新备份或在 `recoveryTime` 之前结束的最新备份可能位于另一分支并还原错误分支的数据。正因如此，驱动会通过 `recoveryTarget.backupID` 固定使用 `Backup` 自身对应的基础备份；而当 `recoveryTime` 早于该备份结束时间时仍会落回插件按时间选择逻辑，在此类多分支归档中可能会落到另一分支。

### GitOps 环境下的幂等性

进行中的恢复可安全接受重复调谐。驱动确保每个 RestoreJob 仅清理一次目标 `Cluster` 与 PVC（通过 `TargetPurged` 条件和标识由哪一个 RestoreJob 清理产生的恢复 `Cluster` 的 `postgres.cozystack.io/restored-server-name` 注解加以保护），在清理期间挂起目标应用的 HelmRelease 防止 Flux 与引导切换产生竞态，并在恢复集群渲染完成后恢复该 HelmRelease。因此恢复中途发生的 Flux 调谐（或控制器重启）会重新附着到正在恢复的集群，而不会将其删除重来。

## Kafka：仅备份 Topic 元数据

`cozy-default-kafka` 策略仅备份 **topic 元数据**，不备份消息数据。其 Job 通过 Kafka Admin API（备份时 `kafka-topics --describe`，恢复时 `kafka-topics --create` + `kafka-configs --alter`）工作，每次运行在 `s3://<bucket>/<namespace>/<application>/<backup-name>/kafka-metadata.txt` 保存一个小型对象。它记录所有非内部 topic 的分区数、副本因子和非默认配置；消息载荷、消费组位移、ACL、配额及 `KafkaUser` 不在范围内，也不支持时间点恢复。驱动会在每次运行前校验 Strimzi `Kafka` 集群处于 `Ready` 状态，且从不修改该集群资源。

这属于“重建集群 topic 拓扑”的流程：就地恢复会将已删除的 topic 重新创建回源集群，恢复到副本则会将源集群的 topic（保留分区数与配置）应用到全新引导的空 `Kafka` 集群。恢复在 topic 集合层面是增量式的——绝不删除目标集群中存在但备份中未记录的 topic——但绝不会静默接受与备份不兼容的既有 topic：如果备份要求更多分区，恢复会自动扩容分区数；如果备份要求更少分区或不同的副本因子，恢复会明确报错失败（指出 topic 名称及两边数值），因为 Kafka 无法就地缩减分区或修改副本因子，无法达到记录状态的恢复绝不应报告 `Succeeded`。恢复出来的 topic 直接通过 Admin API 创建，因此在目标集群上处于**非托管**状态（没有对应的 `KafkaTopic` CR），这是纯 Admin API 驱动可接受的权衡。如果待恢复 topic 的副本因子超过目标集群的 broker 数量，会在 `--create` 阶段失败。topic 配置以**增量**方式恢复（`kafka-configs --add-config`）：备份记录的配置会被重新应用，但备份后手动添加到运行中 topic 的配置不会被移除，因此就地恢复不会将 topic 的配置集精确回滚到备份时刻的状态（恢复仅对分区数和副本因子进行调谐或报错）。

Admin API 方式带来一项需要注意的后果：如果某个 topic 是在 Kafka 应用的 `spec.topics` 中声明的，Strimzi Topic Operator 拥有该 topic 并会依据 `KafkaTopic` CR 持续调谐其配置，从而还原就地恢复所写入但 CR 中未列出的任何动态配置。因此该策略适用于**带外** topic（直接创建、无 CR）；对于 CR 声明的 topic，`KafkaTopic` CR / GitOps 才是事实来源。恢复到全新空集群不受此影响。若需消息数据持久保护，请改用卷快照策略。端到端示例参见 `examples/backups/kafka-metadata/`。

恢复不是事务性的：它会边读取对象边逐个应用 topic，因此中途失败（如副本因子不匹配或 broker 不可达）会留下已创建的 topic——重新运行恢复是安全的（已有 topic 会被调谐而非重复创建）。与 Rabbitmq 驱动类似，本驱动完全拥有其备份对象，并在删除 `Backup` 时通过阻塞删除的一次性 Job 从存储桶中删除对象，因此按保留策略清理的 `Plan` 不会累积对象；该删除同样是**尽力而为**的，具有与上文 Rabbitmq 相同的放弃条件以及 `backups.cozystack.io/skip-artifact-cleanup` 逃生注解。本驱动另有一项专属注意事项：其镜像内嵌较旧版本的 `curl`（7.76.1），其 `--aws-sigv4` 会在 SigV4 规范主机中遗漏非默认端口，导致所有 S3 后端在带端口的端点上返回 `403 SignatureDoesNotMatch`（该问题在 curl 7.86.0 中修复）。策略脚本使用 `--connect-to` 绕过此问题——对无端口 URL 签名并发送，再将连接重定向至实际端口——因此带端口的端点（`backupStorage.endpoint` 回退值 `…:8333`、`provisionBucket: false`，或启用了 `s3.ingress.enabled: false` 的 SeaweedFS）也能正常工作；其他同级驱动运行 curl 8.x，无需此绕过方案。导出耗时随 topic 数量线性增长——每个 topic 需执行两次 Kafka CLI 调用（每次启动新 JVM，约 1.5–3 秒）——因此包含数百个 topic 的集群需要数十分钟；Job 层通过 `activeDeadlineSeconds` 限制运行时间（默认 30 分钟，与就绪前置条件等待时长一致），因此卡死或无法调度的任务会被 Kubernetes 以 `DeadlineExceeded` 终止（Pod 在脚本最终上传前被杀掉，不会留下孤立对象），而不会无限重试。如果集群的合法导出确实需要更长时间，可通过 BackupClass 参数 `backupTimeout`（Go 时长格式，例如 `2h`）调高上限，该值也会透传至 `Backup` 使恢复使用相同上限。

## 参见

- [应用备份与恢复](/docs/v1.7/applications/backup-and-recovery/) ——面向租户的数据库备份指南（BackupJob、Plan、RestoreJob）。
- [虚拟机备份与恢复](/docs/v1.7/virtualization/backup-and-recovery/) ——面向租户的 VMInstance / VMDisk 备份指南。
- [平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/) ——了解平台配置值中的 `backupStorage` 覆盖项。
