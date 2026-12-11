---
title: 系统组件内存限制
linkTitle: 系统内存限制
description: 了解 Cozystack 为系统组件设置内存限制的原因、调优方法，以及如何暂缓或确认默认限制。
weight: 45
source_digest: sha256:d1b00a3934df9742a32195150fcbfa72601902812e6528702e54b7727bc4a9a6
l10n: mt
translation_review: auto-reviewed
---

Cozystack 会为符合条件的系统命名空间设置默认的容器内存配置，并为节点 DaemonSet 显式设置请求（requests）与限制（limits）。本页解释为何这不仅仅是资源规范问题、如何对其进行调优，以及它刻意不涵盖哪些场景。

## 为什么选择内存限制，而非 PriorityClass

Talos Linux v1.12 引入了一个默认启用的用户态 OOM 处理器，它在内核 OOM killer 触发之前响应内存压力。该处理器从机器侧读取的唯一输入是自身的配置文档，其余信息全部直接来自 cgroupfs，且完全不持有 Kubernetes 客户端。因此，`PriorityClass`（包括 `system-node-critical`）对其选择终止哪个 cgroup 毫无影响。

为系统组件设置优先级以阻止此类查杀看似合理，实则毫无作用。当然，这一结论仅针对该用户态处理器，优先级在其他场景中绝非无用：它依然控制着调度器抢占、kubelet 驱逐顺序以及 kubelet 提供给内核 OOM killer 的 `oom_score_adj`。但杀死这些 Pod 的并不是这三者中的任何一个。该处理器唯一采用的排序依据是 Kubernetes **QoS 类别**——且是从 cgroup 路径而非 Pod 对象推断而来——这与优先级属于完全不同的维度，因此没有内存限制的 `system-node-critical` Pod 与其他普通 Pod 一样都是候选终止目标。

处理器使用 CEL 表达式为每个 Pod 的 cgroup 评分。在 Cozystack 当前为宿主机节点搭载的 Talos v1.14.2 中，默认表达式为：

```
memory_max.hasValue() ? 0.0 :
  {Besteffort: 1.0, Burstable: 0.5, Guaranteed: 0.0, Podruntime: 0.0, System: 0.0}[class] *
    double(memory_current.orValue(0u))
```

评分为 0 的 cgroup 会被完全排除在候选集之外。只要 Pod 中的所有容器都设置了内存限制，其 Pod cgroup 上就会写入 `memory.max`，评分为 `0.0`，绝不会被选中。反之，没有设置内存限制的 Pod 无论实际占用多小，都会一直留在候选集中。

由此产生三个容易踩坑的推论：

- 只有**限制（limit）**能带来免疫。内存**请求（request）**仅将 Pod 从 BestEffort 提升至 Burstable，在默认的 `strictCgroupClassOrdering: true` 下只意味着“排在第二批被杀”而非“免于被杀”——只有当没有符合条件的 BestEffort cgroup 时才会考虑 Burstable cgroup，再在同类别内按得分排序。该配置引入于 v1.13.4；在 v1.13.0 至 v1.13.3 上仅凭得分决定，导致一个占用较大的 Burstable Pod 甚至可能比占用较小的 BestEffort Pod 先被终止。
- Pod 中的**每一个**容器都必须设置限制，包括初始化容器（init container）。只有全部容器都设置了限制时，kubelet 才会写入 Pod 级的 `memory.max`，因此只要有一个未设限制的 sidecar，整个 Pod 就会重新落入候选集。
- CPU 限制与此无关。评分表达式只能访问 cgroup 路径、QoS 类别以及 `memory.max`、`memory.current` 和 `memory.peak`——完全不涉及任何 CPU 信息。

此外，终止目标的选择与触发原因也是解耦的：引发内存压力的 cgroup 与收到 `SIGKILL` 的 cgroup 在设计上并无关联。实际运行中，带有内存限制的绝大多数是租户工作负载（托管应用通过资源预设配置了规格，配置了 `resourceQuotas` 的租户命名空间也有自带的默认限制），而在引入本文所述机制之前，系统组件几乎全都没有设置限制。这就颠倒了预期顺序：无论是什么触发了内存压力，仅占用几十 MB 且完全无关的 `metallb-speaker` 或 `linstor-satellite` 反而会被反复终止，直至压力缓解。在 Talos v1.13.x 上，哪怕只是单个租户工作负载在自身数 GB 的限制内剧烈颠簸，也足以通过[下文](#when-the-trigger-itself-is-the-problem)所述的节点级 PSI 条件触发处理器。

## Cozystack 的处理方式

**在符合条件的系统命名空间中配置默认 LimitRange。** `cozystack-operator` 会在其调谐的每个名称不以 `tenant-` 开头的命名空间中维护一个名为 `cozystack-system-defaults` 的 `LimitRange`，为未声明内存配置的容器注入默认值。它覆盖了上游 Chart 未暴露 `resources` 配置项的容器。已存在外部内存策略或存在未解决安全暂缓（hold）的命名空间会被排除。

**为节点 DaemonSet 显式设置请求与限制。** 各 Chart 还会为运行在每个节点上的 DaemonSet 设置真实数值——包括 cilium agent 及其初始化容器、metallb speaker、frr-k8s 控制器及其 sidecar、linstor satellite（含 plunger 和 drbd-logger）、virt-handler、fluent-bit、node-exporter、multus 及其初始化容器、velero node-agent 以及全部三个 kubevirt-csi-node 容器。这些请求值贴合实测用量，能为调度器提供有效信号；LimitRange 无法做到这一点，因为它必须对命名空间内所有容器应用同一个值，因而不得不将默认请求设得极小。kube-ovn 未出现在此列表中，是因为其内置 Chart 本身就已同时设置了请求与限制。

Operator 的 LimitRange 在 `tenant-` 前缀处止步，绝不会作用于租户命名空间。租户命名空间仅在配置了 `resourceQuotas` 时才会从 tenant Chart 获得专属的 `tenant-range-limits`（默认为空）。因此未设内存限制的租户工作负载仍会留在驱逐候选集中，这既符合上游设计初衷，也恢复了前文所述的正确优先顺序。

## 调优

安装程序提供两个配置值，默认均为空（由 Operator 自身默认值生效）：

| 配置值 | Operator 标志 | 默认值 |
|---|---|---|
| `cozystackOperator.systemNamespaceMemoryLimit` | `--system-namespace-memory-limit` | `32Gi` |
| `cozystackOperator.systemNamespaceMemoryRequest` | `--system-namespace-memory-request` | `32Mi` |

此处的限制是上限而非预留，且默认值刻意远高于任何实际工作集。只要 cgroup 带有 `memory.max`（无论数值多大），处理器就会将其排除在候选集之外，因此该默认值买到的是免于被误杀的保护，而非精确贴合的上限。之所以设得如此之高，正是因为下文的扫描只能看到**声明的请求值**，看不到容器真实的常驻内存集；上限设得过低可能会把某个未经实测组件原本罕见的压力查杀变成确定性的 OOM 查杀。调高上限几乎没有代价，调低上限则暗藏风险——若需收紧，建议先在单个组件自己的 Chart 中调整，再考虑全局下调。

**限制值必须高于任何系统命名空间中最大的内存请求值。** 如果注入的默认限制低于容器自身的请求值，Pod 会在准入阶段被直接拒绝而无法启动。调低上限前，请先列出所有现有请求——Operator 正是以 `cozystack.io/system=true` 标签来识别系统命名空间并创建 LimitRange 的：

```bash
for ns in $(kubectl get ns -l cozystack.io/system=true -o jsonpath='{.items[*].metadata.name}'); do
  kubectl get pods -n "$ns" -o json | jq -r --arg ns "$ns" '
    .items[]
    | [.spec.containers[], (.spec.initContainers // [])[]][]
    | select(.resources.requests.memory != null)
    | "\($ns)\t\(.name)\t\(.resources.requests.memory)"'
done | sort -u
```

**保持默认请求值足够小。** Operator 始终将默认限制与默认请求配对设置，因为只设 `default` 而不设 `defaultRequest` 的 `LimitRange` 会让每个容器的请求等于其限制，在调度时直接预留整个上限。请注意，将 `systemNamespaceMemoryRequest` 留空并不会造成这种情况：安装程序值为空时会省略该标志，从而使用 Operator 默认的 `32Mi`。该参数仅用于调大或调小请求值，留空并不能关闭默认请求。

此外，如果请求值超过限制值，Operator 会直接拒绝启动。`defaultRequest` 高于 `default` 的 `LimitRange` 会被 API 服务器拒绝，进而卡死所有系统包的命名空间调谐，因此该校验提前到了启动阶段而非应用阶段。

将限制设为 `0` 可禁用此功能，因此该开关是可逆的。请注意这与留空不同：留空会采用 Operator 的 `32Gi` 默认值。

禁用此功能后，在下一次 Package 调谐时，Operator 会按 `app.kubernetes.io/managed-by: cozystack-package-controller` 在全集群列出 LimitRange，并删除它拥有的所有对象（包括已无活跃 Package 指向的命名空间中的残留对象）。不带该属主标签的同名 LimitRange 会保持原样。功能开启期间同样遵循此属主边界：如果命名空间中已存在名为 `cozystack-system-defaults` 的外部对象（即便其中只包含 CPU 或存储策略），Operator 既不会覆盖也不会接管它，因此在名称空出之前，该命名空间不会获得 Cozystack 的默认内存配置。

## 暂缓与确认默认值

**在集群管理员确认之前，不安全的默认值会被暂缓应用。** 在应用之前，Operator 会扫描 Deployment、StatefulSet、DaemonSet、CronJob、Job 和 Pod（含初始化容器），检查是否存在内存请求高于目标默认限制且未显式设置限制的容器。一旦发现可见的阻塞项，Operator 会撤回受管的 LimitRange 并在 Namespace 上记录暂缓（hold）。单纯删除 Pod 或模板并不会解除暂缓，因为其他控制器在删除与重建之间的空隙也可能出现同样的空白快照。

即便没有可见阻塞项，调低此前已应用的默认值也会触发暂缓。因为 LimitRanger 会将其默认值持久化到已准入的 Pod 上，Pod 上保存的 limit 并不能证明工作负载源清单本身声明了限制。Operator 会独立于 LimitRange 记录上一次应用的限制值，不会依据 Pod 的 `limits` 字段或 `kubernetes.io/limit-ranger` 注解擅自推断允许收紧。

集群级的 Namespace 上带有 `operator.cozystack.io/system-memory-state` 注解，其内容为一个 JSON 对象，包含 `version`、`lastLimit`，以及暂缓时的 `hold`、`target` 和 `reason`。这是由 Operator 维护的安全状态，在控制器重启、LimitRange 删除、Package 目标移除以及禁用功能后均会保留。切勿为了解除暂缓而删除或编辑该注解，否则会丢弃保护后续 Pod 准入的依据。无效状态会阻塞新默认值的应用，直至集群管理员将其修复。

查看暂缓详情及所需的确认令牌：

```bash
kubectl get namespace <namespace> -o json | jq -r '
  .metadata.annotations["operator.cozystack.io/system-memory-state"]
  | fromjson | {reason, target, acknowledgement: (.hold + ":" + .target)}'
```

确认之前，请检查所有受影响工作负载的源定义，包括扫描器无法读取的自定义资源和静态 Pod 清单。请为受影响容器显式设置不小于其请求的限制值、在合理情况下降低其请求值，或调高配置的默认值。当前运行中 Pod 上被自动注入的默认值并非有效源声明。同时请核查实际内存用量：通过准入检查并不代表过小的运行时上限是安全的。

将针对当前目标报告的确切 `acknowledgement` 值复制到另一个注解中：

```bash
kubectl annotate namespace <namespace> \
  operator.cozystack.io/system-memory-ack='<hold>:<target>' --overwrite
```

此操作需要修改集群级 Namespace 的权限，租户的命名空间级 RoleBinding 不具备该权限，Operator 也不会额外授予确认权限。每个令牌仅授权其对应的暂缓代次（hold generation）与规范化目标值。更改配置的目标值会轮转暂缓代次，即便改回先前的值也是如此。Operator 仅消费一次匹配的令牌；如果此时仍存在请求高于默认值的具体阻塞项，令牌会被拒绝并移除，暂缓状态继续保留。确认操作绝不会覆盖外部 LimitRange。

确认成功且扫描通过后，配置的默认值即被应用。现有 Pod 保留原有资源配置，新默认值对后续准入的 Pod 生效。Package 调谐除响应常规事件外，还会每 5 分钟定时执行一次，因此在空闲集群上确认与工作负载变更也会自动推进（受限于控制器队列与 API 可用性）。暂缓原因和所需令牌可在 Namespace 注解及 Operator 日志中查看：

```bash
kubectl -n cozy-system logs deploy/cozystack-operator | grep "withholding the default container memory limit"
```

禁用再重新启用此功能后，暂缓状态仍会保留；在暂缓状态下修改目标配置值需要重新确认新的令牌。当不再有任何活跃 Package 指向某命名空间时（综合考虑共享该命名空间的所有 Package），Operator 会移除其 LimitRange，但 Namespace 安全状态仍会保留以备日后重装。将限制设为 0 会移除受管默认值，即便安全状态无效亦然。

**已有其他 LimitRange 管理内存的命名空间会被跳过。** 如果某个系统命名空间（包括 `kube-system`）已经存在任何涉及内存字段的 LimitRange，Operator 不会向其中写入内容，且会撤回此前写入的对象。无论是 `Container` 还是 `Pod` 作用域，只要包含内存字段均计入：第二个 `default` 会使实际生效的上限取决于 `LimitRanger` 的遍历顺序；低于此默认值的 `max` 或高于默认请求的 `min` 会直接拒绝 Pod；`maxLimitRequestRatio` 也会拒绝 Pod（因为 32Gi 默认限制相对 32Mi 默认请求的比例高达 1024:1）。之所以同时纳入 `Pod` 作用域，是因为此类冲突无法提前判定——单容器默认值是否突破 Pod 级上限取决于尚未创建的 Pod 最终包含多少个容器。仅限制 CPU 或存储的 LimitRange 不涉及内存，可以正常共存。请注意，撤回后该命名空间将完全交由管理员的策略管理：若管理员的 LimitRange 给出的容器默认内存低于某些容器自身的请求，由此引发的准入拒绝需由管理员自行处理，即便没有 Cozystack 该问题同样会发生。

LimitRange 仅在准入时修改对象。现有 Pod 在重启前会继续以无限制状态运行，因此保护会随着工作负载滚动更新逐步落地，而不会在配置应用瞬间立即覆盖所有运行中 Pod。

## 验证

确认 Pod 的 cgroup 确实写入了 `memory.max`——起决定作用的是这一属性，而非 QoS 类别。Talos 在统一 cgroup v2 层级下使用 `cgroupfs` 驱动运行 kubelet，因此 Pod cgroup 是一个以带连字符的 Pod UID 命名的目录：

```bash
POD_UID=$(kubectl get pod <pod> -n <ns> -o jsonpath='{.metadata.uid}')
NODE=$(kubectl get pod <pod> -n <ns> -o jsonpath='{.spec.nodeName}')
NODE_IP=$(kubectl get node "$NODE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
talosctl -n "$NODE_IP" read "/sys/fs/cgroup/kubepods/burstable/pod$POD_UID/memory.max"
```

如果返回的是具体字节数而非字面量 `max`，说明该 Pod 已不在终止候选集中。注意 `talosctl -n` 接受的是机器地址而非 Kubernetes 节点名，因此需要先查询地址而非直接复用 `nodeName`。

请留意路径中的 QoS 分段，切勿想当然推算。BestEffort 和 Burstable Pod 分别位于 `kubepods/besteffort/` 和 `kubepods/burstable/` 下，但并不存在 `guaranteed` 目录：kubelet 仅为前两类创建 QoS 级 cgroup，Guaranteed Pod 直接位于 `kubepods/pod<uid>` 下。为避免猜测，可直接列出向下两级的 Pod 目录：

```bash
talosctl -n "$NODE_IP" ls -d 2 -t d /sys/fs/cgroup/kubepods
```

`talosctl read` 需要具备 `os:admin` 权限的 talosconfig，且每次调用只能针对单个节点。也可以通过 `kubectl debug node/$NODE --profile=sysadmin` 在 `/host/sys/fs/cgroup` 下读取同一文件，但这依赖于 kubelet、调度器以及允许特权 Pod 的命名空间——恰恰在你需要排查问题时，这些环节都比 Talos API 更不可靠。

查看处理器实际终止了哪些目标：

```bash
talosctl -n <node> get oomactions -o yaml
```

每条记录都包含目标被选中时的得分、其中各进程的命令行以及触发时的上下文转储。请务必加上 `-o yaml`：默认表格仅显示得分，其 `Time` 列读取的是 spec 从未设置的字段，因此显示为空。这是一个保存在内存中的环形缓冲区，记录最近 50 次操作，在 `machined` 重启后不会保留，也不能替代告警——但它结构化且完整，在排查信号上仍优于日志。

一旦命名空间中所有符合条件的 Pod 都设置了限制，健康状态的特征表现为：控制器在内存压力下仍会触发，但找不到任何允许终止的对象：

```bash
talosctl -n <node> logs controller-runtime | grep OOMController
```

该特征的两部分——`OOM controller triggered` 以及随后的 `no eligible cgroup to kill`——均以默认日志级别输出，无需开启调试标志。请注意，结构化字段采用 JSON 而非 logfmt 编码，因此第二行形如 `no eligible cgroup to kill {"component": "controller-runtime", "controller": "runtime.OOMController", "ranked": 0}`。请搜索 `"ranked"` 或消息正文；搜索 `ranked=` 不会匹配任何内容，容易让人误以为处理器未在运行。触发本身并不代表故障。

`talosctl dmesg` 虽然也包含相同日志且更常被人下意识使用，但信息质量较弱：该路径会剥离日志级别和时间戳、在 976 字节处截断，并抑制每种评分错误的前 4 次出现——而一旦评分出现异常，这些恰恰是最关键的日志。

## 未涵盖的范围

**Kubernetes 静态 Pod。** `kube-apiserver`、`kube-controller-manager` 和 `kube-scheduler` 由 Talos 而非任何 Chart 管理。虽然因 `cozystack-scheduler` 安装在 `kube-system` 中，`cozystack-system-defaults` LimitRange 会下发到 `kube-system`，但它无法作用于静态 Pod：LimitRange 在 API 服务器准入阶段注入默认值，而 kubelet 直接从磁盘文件创建静态 Pod，根本不经过准入流程。调整这些组件的资源属于 Talos 机器配置的范畴。它们的镜像 Pod（mirror Pod）会经过准入：已持久化的镜像 Pod 若存在超限请求且无限制，同样会触发暂缓；调低先前默认值同样需要确认。但若镜像 Pod 在持久化之前就被准入拒绝，扫描器将看不到任何证据，因此其缺失并不代表静态清单本身安全。

**扫描模板之外的未来 Pod。** 自定义控制器可以在不生成 Deployment、StatefulSet、DaemonSet、CronJob 或 Job 的情况下修改期望请求值。如果其首个替换 Pod 在准入时即被拒绝，扫描器将看不到新 Pod。副本数为 0 的无属主 ReplicaSet 存在同样的盲区。`RequestsOnly` 模式的 VPA 也可能在默认值生效后引入未曾见过的请求值。暂缓机制可防止自动下调及在观测到阻塞项后自动恢复，但无法校验未来任意自定义资源变更。请为这些工作负载配置显式资源，并关注其准入错误。

**少数上游未暴露 `resources` 配置项的内置容器**——包括四个 frr-k8s `cp-*` 初始化容器、kube-ovn 的 `hostpath-init` 和 `install-cni` 初始化容器，以及 Chart 完全未暴露 resources 字段的 `cozy-proxy`。它们仅受命名空间 LimitRange 覆盖。这已足以免受用户态 OOM 查杀（因为默认限制已向 cgroup 写入 `memory.max`），但它们的请求值只是通用的极小默认值，而非基于实测用量拟合的值，因此调度器对它们的感知不如前述 DaemonSet 准确。要彻底解决需推动上游修改。

**可选组件** `hami` 和 `kilo` 未设置 Chart 级数值，因为缺乏实测依据而凭空编造资源数值反而不如采用全局默认值。

## 当触发条件本身成为问题 {#when-the-trigger-itself-is-the-problem}

为系统组件设置内存限制可以避免它们成为**被杀对象**，但无法阻止处理器**被触发**，持续处于真实内存压力下的节点仍会不断触发。v1.14.2 的默认触发条件为：

```
(multiply_qos_vectors(d_qos_memory_full_total, {System: 8.0, Podruntime: 4.0}) > 3000.0 &&
 multiply_qos_vectors(qos_memory_full_avg10, {System: 1.0, Podruntime: 1.0}) > 5.0 &&
 time_since_trigger > duration("5s"))
```

该表达式仅在 `System` 和 `Podruntime` cgroup 出现内存停顿时触发，因此局限于 Pod 内部的内存压力不会触动它。它历经四次演进才定型为如今的形式：[siderolabs/talos#12602](https://github.com/siderolabs/talos/pull/12602) 在 v1.13.0 中用按 QoS 区分的形式取代了最初的全局 PSI 触发器，[#12632](https://github.com/siderolabs/talos/pull/12632) 添加了 `qos_memory_full_avg10 > 5.0` 合取条件以降低敏感度，[#13725](https://github.com/siderolabs/talos/pull/13725) 在 v1.13.6 中添加了 `5s` 冷却时间，而 [#13895](https://github.com/siderolabs/talos/pull/13895) 在 v1.14.0 中移除了第二条子句 `memory_full_avg10 > 75.0 && time_since_trigger > duration("10s")`。那条子句是一个不分诱因的全局 PSI 兜底条件：即便节点仍有空闲内存，单个工作负载在自身 cgroup 限制内剧烈抖动也可能将根 `memory_full` 推高至 75 以上。所有仍运行 v1.13 版本的节点（包括租户 Kubernetes 工作节点）都带有该子句。由于租户工作节点的机器配置由 `kubernetes-nodes` Chart 渲染且不接受额外配置文档，下述变通方案仅适用于宿主机节点。

在 v1.13 宿主机节点上，无需升级即可通过 `OOMConfig` 机器配置文档应用 v1.14 的触发条件以移除该兜底子句——代价是放弃在内核 OOM killer 介入前的最后一道兜底保护。该文档还接受 `cgroupRankingExpression`、`strictCgroupClassOrdering` 和 `sampleInterval`，未设置的字段均保持默认值，因此此处仅覆盖触发器即可：

```yaml
apiVersion: v1alpha1
kind: OOMConfig
triggerExpression: |-
  (multiply_qos_vectors(d_qos_memory_full_total, {System: 8.0, Podruntime: 4.0}) > 3000.0 &&
   multiply_qos_vectors(qos_memory_full_avg10, {System: 1.0, Podruntime: 1.0}) > 5.0 &&
   time_since_trigger > duration("5s"))
```

更推荐从根源修复产生压力的工作负载。v1.14 上持续触发意味着系统和运行时 cgroup 仍在不断因内存停顿，为不断侵占节点内存的 Pod 设置上限才能治本。在 v1.13 上，持续触发还可能源于某个 Pod 顶着自身内存上限频繁回收内存，此时调高该 Pod 的内存限制即可缓解。
