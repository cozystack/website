---
title: 分布式链路追踪
linkTitle: 分布式链路追踪
description: 如何从工作负载发送链路追踪数据、各托管引擎的埋点能力，以及租户如何共享同一个链路追踪存储。
weight: 37
source_digest: sha256:0eef793bfb6ecd12605d82d71ad31e77226fd0fa38593eaaf4b166a22eb43008
l10n: mt
translation_review: auto-reviewed
---

分布式链路追踪（distributed tracing）是 Cozystack 中除指标（VictoriaMetrics）和日志（VictoriaLogs）之外的第三大可观测性信号。本指南说明平台提供的能力、如何从你的工作负载发送链路追踪数据、各个托管引擎自身能够及不能产出哪些链路数据，以及租户如何共享同一个链路追踪存储而无需各自独立部署。相关设计参见 [cozystack/community `design-proposals/distributed-tracing`](https://github.com/cozystack/community/tree/main/design-proposals/distributed-tracing)。

## 平台提供的能力

一旦配置了链路追踪，租户的 Monitoring 应用会部署两个组件：

- **VictoriaTraces 后端**：对应每个 `tracingStorages` 条目部署一个实例（`cluster` 模式下为 `VTCluster`，`single` 模式下为 `VTSingle`），同时配置名为 `vtraces-<entry name>` 的 Grafana Jaeger 数据源用于查看其 span。
- **按租户部署的 OpenTelemetry Collector**：面向应用的 OTLP 摄取网关，在租户命名空间内可通过以下地址访问：
  - **`otel-traces:4317`**：基于 gRPC 的 OTLP
  - **`otel-traces:4318`**：基于 HTTP 的 OTLP

该 collector 会执行头部采样（head sampling，默认 10%）以及可选的属性脱敏，随后将 span 转发给后端。collector 运行在你的租户命名空间内，因此工作负载到它的流量始终留在命名空间内部。使用默认的按租户独立后端时，span 同样留在租户命名空间内；启用[共享集中式链路追踪](#共享集中式链路追踪)后，collector 会将 span 转发至 `tenant-root` 中的共享存储。

平台**不会**替你生成 span：产出 span 是工作负载自身的职责。平台提供的是传输通道、存储和多租户隔离；最终可见的链路*深度*取决于每个应用或引擎的埋点方式。

## 从应用发送链路追踪（客户端侧）

这是主要接入路径，适用于任何具备 OpenTelemetry 埋点（代码中的 OTel SDK 或自动埋点代理）的工作负载。**无需**硬编码端点地址，只需通过标准 OpenTelemetry 环境变量将工作负载指向命名空间内的 collector：

```yaml
env:
  # Send to the per-tenant collector over OTLP/HTTP (use :4317 for gRPC).
  - name: OTEL_EXPORTER_OTLP_ENDPOINT
    value: "http://otel-traces:4318"
  - name: OTEL_EXPORTER_OTLP_PROTOCOL
    value: "http/protobuf"
  # Name this service and the environment it runs in.
  - name: OTEL_SERVICE_NAME
    value: "my-app"
  - name: OTEL_RESOURCE_ATTRIBUTES
    value: "deployment.environment.name=production"
```

这些环境变量由 OpenTelemetry 规范定义，官方 SDK 和代理均可读取，但各语言对每个变量的支持程度有所不同：请对照[规范兼容性矩阵](https://github.com/open-telemetry/opentelemetry-specification/blob/main/spec-compliance-matrix.md)确认你的 SDK。对于 JVM 工作负载，可以挂载 OpenTelemetry Java 代理（`-javaagent:/otel/opentelemetry-javaagent.jar`），无需修改代码即可由上述变量驱动。若改用 gRPC，请将端点设为 `http://otel-traces:4317` **并**设置 `OTEL_EXPORTER_OTLP_PROTOCOL=grpc`；不过在使用[共享集中式链路追踪](#共享集中式链路追踪)时请坚持使用 HTTP，因为超出租户写入速率而被拒绝的 span 仅在 HTTP 下会触发重试，同时请将单次导出请求控制在 3 MiB 以下。

无需自行标记租户：按租户部署时后端本身即归属该租户，而在共享集中式模式下，平台会自动将每个 span 归属到对应租户。`service.namespace` 用于对你的自有服务进行分组（例如按团队分组），而非用于标识租户。

span 抵达后，即可在 Grafana 的 **Explore** 中选择对应的链路追踪数据源查看。

> **跨信号关联尚未接通。** 跨信号跳转（按 `trace_id` 从 span 跳转至日志、以及从 span 跳转至 RED 指标）属于设计规划的一部分，但目前尚未配置：链路追踪数据源未配置指向日志或指标的链接，也未启用 `spanmetrics` connector 生成 span 指标。在后续工作落地前，链路追踪数据仅支持独立查看。

## 各托管引擎的链路产出能力

不同引擎的追踪深度存在差异，因为 sidecar 无法窥探服务端进程*内部*。大多数托管服务本身**不会**发出 OTLP span，其链路追踪依赖客户端侧埋点（对访问它们的应用进行埋点）。

| 引擎 | 服务端是否产出 OTLP span？ | 获取链路追踪的方式 |
| --- | --- | --- |
| **ClickHouse** | 部分支持：具备原生 span *系统表*，无推送能力且默认禁用 | 服务端可将内部查询 span 记录到 `system.opentelemetry_span_log`，但 Cozystack Chart 移除了该表（见下文）。通过客户端上下文传播获取端到端链路。 |
| **PostgreSQL** | 否（受扩展限制） | 语句级 span 需要 `pg_tracing` 扩展，但该扩展不在 `sharedPreloadLibraries` 白名单中，且无法通过 `parameters` 设置 `shared_preload_libraries`。请使用客户端埋点。 |
| **Kafka** | 否（Broker） | Broker 不产出请求 span；请对生产者/消费者进行客户端埋点。JVM 客户端可使用 OTel Java 代理。 |
| **RabbitMQ** | 否（非 OTLP） | `rabbitmq_tracing` 插件产出的是 RabbitMQ 格式事件，而非 OTLP。请对发布者/消费者进行客户端埋点。 |
| **NATS** | 否 | 服务端消息追踪产出的是 NATS 格式事件，而非 OTLP。请对客户端埋点（上下文通过消息头传播）。 |
| **MariaDB** | 否 | 无服务端 OTLP 支持。请对应用进行客户端埋点。 |
| **Redis** | 否 | 无服务端 OTLP 支持。请对应用进行客户端埋点。 |

结论很明确：对于上述所有引擎，获取有效请求链路的方式都是**对发起查询或消息的应用进行埋点**，并按上文方式指向 `otel-traces`。只要正确传播上下文，该引擎就会作为 span 出现在你的应用链路中。

## ClickHouse：内部查询 span

ClickHouse 是唯一能原生生成 span 的引擎：它可以将查询执行 span 记录到 `system.opentelemetry_span_log` 系统表中，并参与客户端通过 W3C `traceparent` 请求头传播的链路。但 Cozystack 的 ClickHouse Chart 在服务端配置中与其他禁用的系统日志一并移除了该日志，且 ClickHouse 应用并未暴露重新开启它的配置项，因此目前无法获取这些 span。

即便启用了该日志，ClickHouse 本身也**没有原生 OTLP 推送能力**：要将这些 span 送入 collector 进而在 Grafana 中查看，需要一个读取 `system.opentelemetry_span_log` 并转发 OTLP 的采集器，而 Vector 和 Fluent Bit 目前均不具备该能力。这两项均属后续演进工作；目前与其他引擎一样，端到端请求链路需通过客户端埋点获取。

## 采样、脱敏与多租户隔离

- **采样**：collector 默认以 10% 的比例对链路执行头部采样（`tracingCollector.samplingPercentage`）。采样决策基于 trace ID 做出，因此被保留的链路会完整保留其所有 span，且多个 collector 副本之间的决策完全一致。高负载应用大约保留十分之一的链路，从而避免压垮后端。
- **脱敏（PII）**：span 属性可能包含敏感数据（带字面量的 SQL 文本、参数、连接字符串等）。将这些键名列在 `tracingCollector.redactAttributes` 中即可在导出前将其剔除。
- **多租户隔离**：使用默认的按租户独立后端时，span 绝不会离开租户命名空间，且只有该租户自己的 Grafana 可以读取。使用共享集中式链路追踪时，span 存储在 `tenant-root` 中；下文说明各租户在其中如何实现隔离。

## 共享集中式链路追踪

租户不必各自运行一套 VictoriaTraces 后端，可以将 span 统一发送至 `tenant-root` 中的单个共享存储。应用侧无需任何改动：应用仍发送到本命名空间内的 `otel-traces`，再由 collector 转发至共享存储。

### 托管共享存储（tenant-root）

`tenant-root` 通过在其 Monitoring 应用上设置 `tracingCentralHost: true`，并配置一个名为 `generic` 且处于 `cluster` 模式的 `tracingStorages` 条目来开启托管；此后，该存储会向所有选择加入的租户共享。`tenant-root` 中的一个 vmauth 位于该存储前端，所有集中式租户的 collector 和 Grafana 都经由该 vmauth 访问。

所有集中式租户与 `tenant-root` 共享该存储的磁盘空间和保留策略，不会为单个租户预留专属配额。每个链路存储都受磁盘用量上限约束：若未设置 `retentionDiskUsageBytes`，当卷使用率达到 80% 时会丢弃最早一天的数据。不过 VictoriaTraces 始终会保留最近两天的数据，因此仅靠磁盘上限无法阻止高速写入者填满存储卷。

该功能不设按租户的白名单：只要开启了托管，任何设置了 `tracingCentral` 的租户（包括嵌套子租户）都会被接纳。若 `tenant-root` 需要限制共享范围，请保持 `tracingCentralHost` 关闭。

### 按租户写入速率限制

由于仅靠磁盘上限无法约束高速写入者，每个集中式租户还会受到写入速率限制，由平台通过平台 Package 中的 `monitoring.tracingCentralTenantBytesPerSecond` 设置——该值为每秒字节数的整数，最大不超过 1099511627776（1 TiB/s），任何其他值都会导致平台渲染失败。默认值约为 97 KiB/s，在该速率下单个租户在两天内最多写入默认 10Gi 存储的磁盘上限，因此扩容存储时请同步调高该速率。速率按未压缩且在 collector 采样之前的数据量统计，因此实际写入存储的是经采样和压缩后的份额。修改该参数后会通过 `cozystack-values` Secret 下发至所有租户的 collector，并使所有租户中的对应 release 升级一次。

Cozystack 附带的 collector 内置了限流处理器，每个集中式租户的 collector 都会执行该速率限制，并将配额均摊到各个副本：如果发送方的连接固定在单个副本上，则仅获得该副本的份额。超出速率的数据会被拒绝。OTLP/HTTP exporter 会收到 429 并自动重试；OTLP/gRPC exporter 会收到不带 OTLP 规范所要求 `RetryInfo` 的 `RESOURCE_EXHAUSTED`，因而会直接丢弃这些 span。解压后超过 3 MiB 的请求会被返回 400 拒绝，且 exporter 不会重试。因此，集中式租户的应用应使用 HTTP 导出，并将每个批次控制在 3 MiB 以下。

限流器的状态保存在各 collector Pod 的内存中，且每个 Pod 启动时都拥有满额初始配额，因此 Pod 启动时最多允许突发超出限速 5 MiB（若该 Pod 单秒配额更大，则以单秒配额为准）。为此，共享集中式链路追踪最多允许 10 个 collector 副本，超过该数量会导致租户的 Monitoring 渲染失败。该速率仅限制单个租户而非所有租户的总和：多个租户同时顶格写入仍可能超出磁盘上限，请根据接入租户数量合理规划卷容量。

### 为租户开启加入

在 Tenant 上设置 `tracingCentral: true`（同一租户必须同时启用 `monitoring: true`）。租户 Chart 随后会渲染 collector 和 Grafana 访问 vmauth 所需的出站网络规则，并将租户的 Monitoring 切换至共享存储。如果 `tenant-root` 未托管共享存储，租户的 Monitoring 渲染会直接失败并提示缺少前置条件，而不会静默丢弃 span。

在租户的 Grafana 中，共享存储显示为 `traces-central` 数据源。如果租户仍保留了自己的本地存储条目，这些本地存储的数据源会继续保留，以便在移除条目之前仍可查阅切换前已存储的链路数据。

### 隔离机制与信任边界

存储本身不执行鉴权，而是从请求头中读取租户标识。每个集中式租户会获得两个固定绑定单一账号（由其命名空间名称和 UID 派生）的 VMUser：一个供 collector 使用（仅允许写入），一个供 Grafana 使用（仅允许读取），分别对应各自的 Secret（`traces-central-credentials` 和 `traces-central-reader-credentials`）。vmauth 会覆盖客户端发送的任何账号头。Tenant Pod 只能访问 vmauth 代理端口，且仅限带有 collector 或 Grafana 标签的 Pod 凭本租户凭据访问。因此，共享存储的各租户之间无法互相读取或写入链路数据。

在自身账号范围内，租户也只能通过其 collector 写入，从而保证写入速率限制始终生效。Grafana 的登录凭据不具备写权限，因此试图通过 Grafana 数据源代理发送的写请求（否则 vmauth 会将其路由到存储）不会命中任何路由。collector 和 Grafana 镜像由平台固定，无法从 Monitoring 应用中修改；且 `oidc.customConfig.secretRef` 引用的 Secret 中仅有 `auth.ini` 键会被挂载进 Grafana，从而防止 collector 密码暴露给租户可定制的 Pod。

`tenant-root` 位于共享存储的信任边界之内。其工作负载可直接访问存储，任何获知某租户账号的工作负载均可读写该账号的数据。凡是获准登录 `tenant-root` Grafana 的用户，均可通过 `tenant-root` 自身直连存储（不经 vmauth）的数据源读取所有账号的数据。具体准入范围取决于 `tenant-root` Grafana 的 OIDC 模式：`System` 模式下为 `tenant-root` 自身的用户组（这些组本就在其下所有租户中拥有同等访问级别）；`CustomConfig` 或 `None` 模式下则为该配置所允许的用户。

### 生命周期

- **账号随命名空间绑定。** 账号由命名空间名称和 UID 派生，因此重建的命名空间（包括从备份恢复的命名空间）会启用新账号，无法查看此前存储的 span。
- **开启集中式模式**会保留租户原有的本地存储及其数据源。刚开启时，在 vmauth 尚未加载该租户登录凭据之前，collector 发送的 span 会收到 401 且 exporter 不会重试，因此这部分 span 会被丢弃。当租户的 `traces-central-credentials` Secret 以新密码重建时也会出现相同现象；而重建 `traces-central-reader-credentials` 后，租户 Grafana 在 vmauth 加载新凭据前发起的读取请求也会收到 401。
- **关闭集中式模式**会移除该租户访问共享存储的登录凭据。此前写入的 span 会保留至存储的保留策略将其清理，关闭期间租户无法读取这些数据；若在同一命名空间重新开启，数据会重新恢复可读。在关闭与 collector 切回本地存储之间的短暂窗口内发送的 span 可能会被丢弃，因为通往共享存储的出站规则会先被移除。
- **删除租户**后，其已写入的 span 仍会保留在共享存储中，直至达到保留周期被清理。

### 停止托管

在 `tenant-root` 停止托管之前，请先在所有集中式租户上关闭 `tracingCentral` 并等待其 Monitoring 完成调谐。只要仍有集中式租户的 VMUser 存在，`tenant-root` 的渲染就会拒绝停止托管并列出仍持有凭据的租户。完全移除 `tenant-root` 的 Monitoring 不属于模板渲染因此不会被拦截，但在所有集中式租户关闭集中式模式之前，这些租户的每一次 Monitoring 渲染都会失败（包括其指标、日志和告警配置的变更）。

两端的拒绝逻辑均在各自渲染时读取对方对象，因此若某个租户在 `tenant-root` 停止托管的同时开启集中式模式，两边可能同时通过校验。此时该租户的 collector 会向已不存在的 vmauth 导出数据，而所有 release 仍报告 Ready，直到该租户的 Monitoring 再次触发渲染。可通过重新开启托管来恢复；若改为关闭该租户的 `tracingCentral`，则会停止静默丢弃，此后在 `tenant-root` 重新托管前再次开启也会被正常拒绝。

## 前置条件

- 租户的 Monitoring 应用已配置 `tracingStorages` 条目或已为该租户开启共享集中式链路追踪，且 `tracingCollector.enabled` 保持开启（默认开启）。
- 若使用共享集中式链路追踪：`tenant-root` 已按上文说明托管共享存储，且 collector 副本数（`tracingCollector.replicas`）不超过 10。
- 工作负载已集成 OpenTelemetry 埋点（SDK 或自动埋点代理）。
