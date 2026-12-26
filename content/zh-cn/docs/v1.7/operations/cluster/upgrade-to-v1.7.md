---
title: 从 v1.6 升级到 v1.7
linkTitle: 升级到 v1.7
description: Cozystack v1.6 集群升级到 v1.7 时的行为变化，以及升级前后需要执行的操作。
weight: 11
source_digest: sha256:ad387070f453acf7f71ee581fff9cdbfdc080c132b4c238b3343e0e326c67f10
l10n: mt
translation_review: auto-reviewed
---

Cozystack v1.7 在多处改变了运行中集群的行为。本页列出了运行 v1.6.x 的集群将面临的各项变更，以及每项变更所需的应对操作。升级本身遵循[升级 Cozystack](/docs/v1.7/operations/cluster/upgrade/) 中的常规流程。请务必先完整阅读本页：多项操作必须在升级开始前完成，一旦升级启动便为时已晚。

{{% alert title="default 变体不会运行平台迁移" color="warning" %}}

在除 `default` 以外的所有变体上，v1.7 平台发布会在任何应用包切换到新 Chart 之前，通过 pre-upgrade hook 执行平台迁移 54 至 60。[`default`](/docs/v1.7/operations/configuration/variants/#default) 变体不会运行任何迁移，因此在该类集群上，你需要自行在升级前完成这些迁移原定针对 SeaweedFS、虚拟机卷热插拔、HTTPCache 和 FoundationDB 执行的步骤。

{{% /alert %}}

## 升级前检查清单

- 每个节点：在节点升级至 Talos v1.14 之前，将 `drbd_transport_tcp` 添加到 Talos 内核模块中。参见 [Talos v1.14](#talos-v114)。
- 每个节点：确保有充足的可用磁盘空间。在测试集群上，节点在平台升级期间曾上报 `DiskPressure`，导致 kubelet 驱逐了 Pod。
- 升级后立即操作：读取迁移 hook 的日志。在测试集群上，运行约 20 分钟后便无法再读取该日志。参见[平台迁移](#platform-migrations)。
- `isp-full` 和 `isp-full-generic`：检查 `networking.podCIDR` 的前缀长度是否为 /20 或更短。参见 [Cilium 地址块](#cilium-address-block)。
- 手动设置过 `cozystack.networking` 变体的集群：将 `cozystack.networking` 加入 `bundles.disabledPackages`。参见[网络变体切换](#networking-variant-switch)。
- 租户（Tenant）Kubernetes 集群：移除 `controlPlane.apiServer.extraArgs` 中与租户控制平面自身设置的标志冲突的条目。参见 [Kamaji 与租户控制平面](#kamaji-and-tenant-control-planes)。
- 租户（Tenant）Kubernetes 集群：为每个租户 kube-apiserver 至少滚动重启两次做好规划。参见 [Kamaji 与租户控制平面](#kamaji-and-tenant-control-planes)。
- 租户（Tenant）Kubernetes 集群：为每个节点池的 Talos 工作节点全部替换一次做好规划。参见[工作节点池变更为 KubernetesNodes 资源](#worker-pools-become-kubernetesnodes-resources)。
- Multus：决定是否允许将参考 CNI 插件写入每个节点的 `/opt/cni/bin`。参见 [Multus 预置 CNI 插件](#multus-stages-cni-plugins)。
- FoundationDB：将所有运行 7.1.x 的集群升级至 7.3，并检查每个集群当前运行的补丁版本。在 `default` 变体上，还需为每个发布设置 `version`。参见 [FoundationDB](#foundationdb)。
- Kubernetes、KubernetesNodes 和 OpenSearch：检查设置了 `images.*` 的发布、运行自定义镜像的 OpenSearch 发布，以及存储了 `version: null` 的 OpenSearch 发布。参见[镜像覆盖](#image-overrides)。
- 启用 `external: true` 的 PostgreSQL：排查显式禁用 TLS 的客户端。参见 [PostgreSQL](#postgresql)。
- PostgreSQL：为每个实例至少重启一次做好规划，并排查仍使用已从 `users` 中移除的角色登录的客户端。参见 [PostgreSQL](#postgresql) 和 [PostgreSQL 与 MariaDB 密码](#postgresql-and-mariadb-passwords)。
- 启用 `external: true` 或 Dashboards 的 OpenSearch：参见 [OpenSearch](#opensearch)。
- Gateway API：检查 `api.<apex>` 提供的证书以及租户命名空间中路由的主机名。参见 [Gateway API](#gateway-api)。
- `VMInstance` 虚拟机：将仅热插拔在运行中虚拟机上的所有卷移至 `spec.disks`。参见[声明式卷热插拔](#declarative-volume-hotplug)。
- 虚拟机磁盘：等待正在运行的导入任务完成。参见[虚拟机磁盘](#vm-disks)。
- 虚拟机实例：修正无法正确配置虚拟机规格的 `resources` 值。参见[其他细微变更](#smaller-changes)。
- Kafka：为每个实例预留维护窗口。参见 [Kafka 迁移至 KRaft](#kafka-moves-to-kraft)。
- 仅限 `default` 变体：固定 SeaweedFS 卷大小上限，检查仅热插拔在虚拟机实例上的卷，并冻结 HTTPCache 或将其从平台中移除。参见 [SeaweedFS 卷大小上限](#seaweedfs-volume-size-limit)、[声明式卷热插拔](#declarative-volume-hotplug) 和 [HTTPCache](#httpcache)。
- 平台升级运行期间，切勿编辑 `Kubernetes` 资源。参见[工作节点池变更为 KubernetesNodes 资源](#worker-pools-become-kubernetesnodes-resources)。

## 平台迁移 {#platform-migrations}

平台迁移版本号将从 v1.6 停留的 54 升至 61。在除 `default` 外的所有变体上，以下迁移会作为平台发布的 pre-upgrade hook 按顺序各执行一次：

| 迁移编号 | 执行内容 |
| --- | --- |
| 54 | 为所有现有 `RedisFailover` 添加新 Redis Operator 所需的标签（`redis-failover.freshworks.com/operator-group: cozystack`），并在其 Redis 或 Sentinel 镜像为空时设为 `redis:6.2.6-alpine`，防止新 Operator 接管实例时意外变更引擎版本。 |
| 55 | 分离已移除的租户 Kubernetes 集群 FluxCD 插件的 HelmRelease，同时不卸载租户集群内部运行的 Flux。参见[移除 FluxCD 插件](#fluxcd-addon-removed)。 |
| 56 | 将每个租户 Kubernetes 集群的工作节点池拆分为按池独立的 `kubernetes-nodes-<cluster>-<pool>` 发布。参见[工作节点池变更为 KubernetesNodes 资源](#worker-pools-become-kubernetesnodes-resources)。 |
| 57 | 为所有未设置有效值的 SeaweedFS 实例写入 `master.volumeSizeLimitMB: 1000`。参见 [SeaweedFS 卷大小上限](#seaweedfs-volume-size-limit)。 |
| 58 | 将 HTTPCache 冻结在集群当前运行的 packages 制品上；若不存在任何实例，则将其从平台中移除。参见 [HTTPCache](#httpcache)。 |
| 59 | 将已热插拔在运行中虚拟机实例上但未列在对应 `VirtualMachine` spec 中的卷复制到该 spec 中。参见[声明式卷热插拔](#declarative-volume-hotplug)。 |
| 60 | 将每个 FoundationDB 发布的 `cluster.version` 版本线迁移至新的 `version` 字段，并将需要关注的 FoundationDB、OpenSearch、Kubernetes 和 KubernetesNodes 发布记录在 `cozystack-version` ConfigMap 的 `cozystack.io/migration-60-needs-attention` 注解中。参见 [FoundationDB](#foundationdb) 和[镜像覆盖](#image-overrides)。 |

升级完成后，`cozystack-version` ConfigMap 会显示迁移所到达的版本号：

```bash
kubectl -n cozy-system get configmap cozystack-version -o jsonpath='{.data.version}{"\n"}'
```

失败的迁移会中止平台升级并在下次尝试时重试；已成功的迁移不会重复执行。

迁移脚本会将执行内容（包括警告）写入 `cozystack-migration-hook` Job 的日志。请在迁移完成后立即查阅。Chart 在 Job 完成后不会主动删除它，但在测试集群上，当节点上报磁盘压力时，该 Pod 的容器日志在运行约 20 分钟后即消失，具体原因尚不明确。

```bash
kubectl -n cozy-system logs job/cozystack-migration-hook
```

如果日志已无法读取，迁移 60 的记录仍保留在其写入 `cozystack-version` ConfigMap 的注解中（仅当迁移记录了至少一个发布时该注解才存在）：

```bash
kubectl -n cozy-system get configmap cozystack-version -o jsonpath='{.metadata.annotations.cozystack\.io/migration-60-needs-attention}{"\n"}'
```

## Talos v1.14 {#talos-v114}

Cozystack v1.7.0 搭载 Talos v1.14.2，内置 DRBD 9.3.4 和 ZFS 2.4.4；v1.6 搭载的是 Talos v1.13.6。平台升级本身不会变更节点的 Talos 版本：各节点仅在你手动升级时变更，以下步骤适用于升级节点的阶段。

**在节点升级到 Talos v1.14 之前添加 `drbd_transport_tcp`。** Talos v1.14 内核不再按需自动加载内核模块，导致 DRBD 在连接对端时无法加载其 TCP 传输模块，节点上所有 DRBD 资源都将停留在 `Connecting` 状态。请在节点的机器配置中紧邻 `drbd` 显式列出该模块：

```yaml
machine:
  kernel:
    modules:
      - name: drbd
        parameters:
          - usermode_helper=disabled
      - name: drbd_transport_tcp
```

Talos v1.13 的 DRBD 扩展中也已包含该模块，因此可以在升级节点前提前应用此配置。talm v0.35.0 及更早版本的 `cozystack` 预设未列出该模块；如果使用这些版本，请在项目的 `values.yaml` 中通过 `extraKernelModules` 添加并在升级节点前应用配置：

```yaml
extraKernelModules:
  - name: drbd_transport_tcp
```

Talos v1.14 支持从 v1.12.0 或更高版本直接升级，并支持 Kubernetes 1.32 至 1.37。有关如何配置和升级节点，请参阅 [talm](/docs/v1.7/install/kubernetes/talm/)。

**节点排空（drain）可能被 PodDisruptionBudget 阻塞。** CloudNativePG 会为每个 PostgreSQL 实例的主节点创建不允许中断的 PodDisruptionBudget（`<release>-primary`）。在测试集群上，`kubectl drain` 在第一分钟内驱逐了节点上的绝大多数 Pod，但对单副本实例主节点或第二副本处于 Pending 状态的实例主节点的驱逐均被拒绝，最终导致 drain 超时退出并使节点保持不可调度（cordoned）状态。排空节点前，请列出所有不允许中断的 PDB，并为其覆盖的工作负载做好停机规划：

```bash
kubectl get poddisruptionbudgets -A -o json \
  | jq -r '.items[] | select(.status.disruptionsAllowed == 0) | "\(.metadata.namespace)/\(.metadata.name)"'
```

**etcd 指标端口迁移至 2383。** Talos v1.14 将 etcd 的 HTTP 端点（如 `/metrics` 和 `/health`）移至 2383 端口上的独立监听器，2379 端口仅提供 gRPC 服务。在由 Cozystack 管理 Cilium 的变体上，主机网络策略 `restrict-system-components` 会与 2379 和 2380 端口一样拒绝来自集群外部对 2383 端口的访问。Cozystack 自带监控不读取这两个端口。如果你在集群内自建了从 2379 端口抓取 etcd HTTP 端点的采集器，需将其改为 2383 端口。

租户（Tenant）Kubernetes 集群不受此影响：其工作节点继续保留由对应 `KubernetesNodes` 节点池指定的 Talos 版本。

## 租户（Tenant）Kubernetes 集群

### 工作节点池变更为 KubernetesNodes 资源 {#worker-pools-become-kubernetesnodes-resources}

`Kubernetes` 资源不再描述工作节点。`spec.nodeGroups` 和 `spec.nodeHealthCheck` 已被移除，每个工作节点池现在都是同一命名空间下独立的 `KubernetesNodes` 资源（`apps.cozystack.io/v1alpha1`），命名为 `<cluster>-<pool>`，并通过 `spec.cluster` 指定所属父集群。节点池规模与机器配置、健康检查设置（`maxUnhealthy`、`nodeStartupTimeout`、`readyUnknownTimeout`、`readyFalseTimeout`）以及自动扩缩容预算 `maxNodeProvisionTime` 均按池设置。节点池创建后 `cluster` 和 `storageClass` 本应保持不变，但 API 仍允许编辑这两项：修改 `cluster` 会导致节点池发布拒绝渲染直至改回原值；修改 `storageClass` 会触发该节点池的工作节点滚动迁移到新的存储类。目前仅控制台会禁止编辑 `storageClass`。

平台迁移 56 会迁移现有集群的节点池。它会为 `spec.nodeGroups` 中的每个节点池创建一个 `kubernetes-nodes-<cluster>-<pool>` 发布（以 `KubernetesNodes` 资源形式呈现），并将该池现有的工作节点对象移交给它。原先未配置 `nodeGroups` 的集群会自动获得一个名为 `md0` 的节点池，采用旧 Chart 的默认配置：`u1.medium` 工作节点、0 到 10 个副本、20Gi 磁盘以及 `ingress-nginx` 角色。

随后升级会将每个节点池的 Talos 工作节点全部滚动替换一次。这是预期行为。v1.7 将每个节点池的 `TalosConfigTemplate` 从固定名称 `kubernetes-<cluster>-<pool>` 改为带内容哈希的 `kubernetes-<cluster>-<pool>-<hash>`，因此节点池的 `MachineDeployment` 会引用新模板，Cluster API 将按节点池的滚动更新策略替换工作节点：一次最多创建 `maxReplicas` 台新机器，同时最多允许一台旧机器不可用。节点池无需任何手动干预，只需在升级窗口内为所有租户集群的工作节点替换做好规划。与任何节点池滚动更新一样，工作节点自身系统盘上的数据（例如 local-path 卷）不会在替换后保留。此次滚动更新还会同步更新因旧固定名称模板而未能跟进的机器配置，并为挂载 `nvidia.com/*` GPU 的节点池加载 v1.7 在机器配置中声明的 NVIDIA 内核模块（Talos 系统扩展只安装模块，不会自动加载）。

平台升级运行期间切勿编辑 `Kubernetes` 资源：在此窗口期内所做的更改会由旧 Chart 渲染，并在新 Chart 到达前导致应用失败。

如果迁移脚本无法接管某个节点池，该节点池会继续运行，但将处于未托管状态。除迁移日志中列出的其他情况外，常见原因包括：`kubernetes-nodes-<cluster>-<pool>` 超过 Helm release 名称 53 个字符的上限（因此 `<cluster>-<pool>` 不能超过 36 个字符）、节点池名称包含 release 名称不允许的字符，或节点池对象归属于其他发布。迁移脚本会为这类节点池的对象添加 `helm.sh/resource-policy: keep` 注解以防被误删，并将每个被跳过的节点池记录在 ConfigMap 中：

```bash
kubectl -n cozy-system get configmap cozystack-migration-56-unadopted -o yaml
```

仅当至少有一个节点池被跳过时，该 ConfigMap 才会存在。迁移 56 不会再次运行，因此这类节点池必须手动重建或接管。

已移除的字段仍会保留在升级后的 `Kubernetes` 资源中，但不再产生任何效果。每次写入仍包含这些字段的资源时，API 都会返回类似 `spec.nodeGroups is ignored on the Kubernetes resource since Phase 2: worker pools are managed as separate KubernetesNodes resources` 的警告。请改用对应的 `KubernetesNodes` 资源修改节点池。`talos.registryMirrors` 是 v1.7 新增字段，仅由 `KubernetesNodes` Chart 读取，因此需要在每个节点池上配置。`Kubernetes` 资源虽然接受该键，但 `kubernetes` Chart 中没有任何模板读取它。

迁移 56 执行后，无法自动将平台回滚至 v1.6：旧 Chart 无法渲染已归属到各节点池独立发布的工作节点对象。

在 v1.7 上新创建的 `Kubernetes` 资源名称最长为 32 个字符；已存在的更长名称的集群可继续运行。在 v1.7 上新建的集群在为其创建 `KubernetesNodes` 节点池之前没有任何工作节点。在默认的 `Proxied` 模式下使用 ingress-nginx 插件时，至少需要一个节点池配置 `roles: [ingress-nginx]`，因为发布租户入口的 Service 会选择带有该角色的工作节点：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: KubernetesNodes
metadata:
  name: mycluster-md0
  namespace: tenant-example
spec:
  cluster: mycluster
  roles:
    - ingress-nginx
  minReplicas: 1
  maxReplicas: 3
  instanceType: u1.medium
```

### 移除 FluxCD 插件 {#fluxcd-addon-removed}

`Kubernetes` 应用的 `addons.fluxcd` 插件已被移除。平台迁移 55 会从管理集群中分离其对应的 HelmRelease 而不卸载任何内容，因此原先启用了该插件的租户集群中的 Flux 会继续以未托管方式运行。如需将其彻底移除，请使用租户集群的 kubeconfig 在租户集群内部卸载这两个 Helm release（先卸载实例，再卸载 Operator）：

```bash
helm uninstall fluxcd --namespace cozy-fluxcd
helm uninstall fluxcd-operator --namespace cozy-fluxcd
```

`Kubernetes` 资源中遗留的 `addons.fluxcd` 键仍会被接受，但不起任何作用。

### Kamaji 与租户控制平面 {#kamaji-and-tenant-control-planes}

Kamaji 从 26.3.6-edge 升级至 26.9.4-edge。Kamaji 现通过 `extraArgs` 的哈希值跟踪租户控制平面的 kube-apiserver 参数，每当哈希值不同时便从头重建参数列表，因此升级后的首次调谐会使每个租户控制平面重建参数并导致其 kube-apiserver 滚动重启一次。此外，与每次 Cozystack 升级一样，当租户的 `kubernetes` 发布切换到新 Chart 时，由于 talos-csr-signer sidecar 镜像变更，kube-apiserver 会再次滚动重启。启用了 OIDC 的租户在 Chart 自身标志生效时还可能滚动重启第三次。请为此提前规划升级窗口。

Kamaji 现在会自行设置一组 kube-apiserver 标志，并丢弃 `controlPlane.apiServer.extraArgs` 中任何同名条目；同时 `Kubernetes` 应用会拒绝渲染此类条目。包含此类条目的租户集群在升级后会停止调谐，直至移除或修正该条目。其中有两个标志会被自动迁移而非拒绝：只要目标字段为空且条目是单个不带引号的 `--flag=value` 字符串，`--enable-admission-plugins=<list>` 会迁入新的 `controlPlane.apiServer.admissionControllers`，`--kubelet-preferred-address-types=<list>` 会迁入新的 `controlPlane.kubelet.preferredAddressTypes`。升级前请先列出需要检查的条目：

```bash
kubectl get kuberneteses.apps.cozystack.io --all-namespaces --output json | jq --raw-output '["--advertise-address","--client-ca-file","--enable-admission-plugins","--service-cluster-ip-range","--kubelet-client-certificate","--kubelet-client-key","--kubelet-preferred-address-types","--proxy-client-cert-file","--proxy-client-key-file","--requestheader-allowed-names","--requestheader-client-ca-file","--secure-port","--service-account-key-file","--service-account-signing-key-file","--tls-cert-file","--tls-private-key-file","--etcd-servers","--etcd-cafile","--etcd-certfile","--etcd-keyfile","--etcd-prefix","--etcd-compaction-interval","--egress-selector-config-file"] as $owned | .items[] | .metadata as $m | (.spec.controlPlane.apiServer.extraArgs // [])[] | select((split("=")[0]) as $f | $owned | index($f)) | "\($m.namespace)/\($m.name): \(.)"'
```

请移除上述命令列出的所有条目（如果标志值写在独立条目中，请一并移除）。上述两个可自动迁移的标志若写为单个不带引号的 `--flag=value` 且对应新字段为空，则无需修改。但需注意，在 Kamaji 更新完成到租户 `kubernetes` 发布升级完成之间的短暂间隔内，包含 `--enable-admission-plugins=` 的租户会使用 Kamaji 默认的准入插件运行 kube-apiserver，其中不包含 NodeRestriction。在测试集群上，该间隔持续了约 7 分钟。

升级后切勿将 Kamaji 回滚到更早的版本。旧版本期望注解中存的是数字，而新版本存的是哈希值；回滚后，在手动将注解 `kube-apiserver.kamaji.clastix.io/args` 改回数字之前，Kamaji 将不再从任何租户控制平面移除你从 `extraArgs` 中删除的标志。

## 网络

### Cilium 地址块 {#cilium-address-block}

在 `isp-full` 和 `isp-full-generic` 变体上，Cilium 现在会从 `networking.podCIDR` 末尾的 /21 地址块中为其路由器和 Gateway API 入口分配地址，Kube-OVN 不再从该地址块分配地址。因此，`networking.podCIDR` 的前缀必须为 /20 或更短；更窄的子网会导致平台渲染失败并报错 `networking.podCIDR <cidr> is too small`。默认的 `10.244.0.0/16` 满足要求。每个节点会从该 /21 块中占用一个 /29，因此这些变体的节点上限为 256 个节点。

现有集群会在 Cilium 发布的 post-upgrade hook（位于 `cozy-cilium` 命名空间的 `cilium-ipam-migration` Job）中完成向该地址块的迁移。该 Job 会先将该地址块从 Kube-OVN 默认子网中排除，再逐个迁移节点，因此每个 Cilium agent 会重启两次：一次因配置变更，另一次在 hook 中执行。如果仍有 Pod 占用该地址块内的 IP，hook 会停止且 Cilium 发布升级失败；Job 日志会列出这些 Pod，重新创建这些 Pod 后，下一次升级重试便会继续进行。失败的 Job 会被保留以便查看日志。已运行 v1.6.5 的集群在该补丁版本中已完成此次迁移：该迁移及其伴随的两次重启仅适用于从 v1.6.4 或更早版本升级的集群。

### Multus 预置 CNI 插件 {#multus-stages-cni-plugins}

在包含 Multus 的变体上，Multus 现在会将上游参考 CNI 插件安装到每个节点的 `/opt/cni/bin` 目录中，包括：bridge、host-local、static、macvlan、ipvlan、vlan、tuning、portmap、firewall、bandwidth、host-device、ptp、sbr 和 vrf。每次 Multus Pod 重建时都会重新写入这些文件并覆盖同名文件。在 Talos 上，其中四个插件（bridge、firewall、host-local 和 portmap）会被替换为 Talos 自带的同版本上游文件。在通用 Linux 节点上，你自行放置的同名插件将被覆盖且无法保留。

如需拒绝此行为，请在升级前在平台 Package 的 `platform` 组件中设置 `networking.stageCniPlugins: false`。升级后再设置此项不会还原已被替换的文件。该值仅接受 `true`、`false` 及其常见 YAML 拼写形式，任何其他值都会导致整个平台渲染失败。

### 东西向流量加密

`networking.encryption.enabled` 是一个新增的可选项，用于在 `isp-full` 和 `isp-full-generic` 上通过 Kube-OVN IPsec 加密跨节点的 Pod 间流量。该项默认关闭，因此升级不会带来任何变化。详见[平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/)。

### 网络变体切换 {#networking-variant-switch}

平台渲染现已禁止直接更改正在运行的 `cozystack.networking` Package 的变体，因为这样做会导致 Operator 删除该 Package 中新变体不再安装的所有 HelmRelease：从 `isp-full` 切换为 `isp-hosted` 会移除 Cilium 和 Kube-OVN，从 `isp-full` 切换为 `isp-slim` 会移除 Kube-OVN。报错信息会提示允许切换所需的配置项：在平台 Package 的 `platform` 组件中将 `networking.acknowledgeVariantChange` 设为目标网络变体名称。

对于曾手动设置过 `cozystack.networking` 变体的集群，升级会一直失败，直至将 `cozystack.networking` 加入 `bundles.disabledPackages`。在这种情况下配置确认项也无济于事，因为平台渲染仍会用 bundle 的变体覆盖手动设置的变体。

### Gateway API {#gateway-api}

以下变更适用于使用了 Gateway API 资源的集群：

- `tenant-*` 命名空间中的 `HTTPRoute`、`TLSRoute` 或 `GRPCRoute` 必须声明非空的 `spec.hostnames`。此前依赖继承监听器主机名的现有路由仍可继续提供服务，但下一次更新（包括渲染该路由的 Chart 执行 Helm 升级）将被拒绝，直至显式声明主机名。
- 在 HTTP-01 模式下，由 TLS 透传（TLS-passthrough）监听器响应的主机名将专属于该监听器，不再在 443 端口上创建 HTTPS 监听器和证书。因此，当启用 `gateway.enabled` 时，发布租户在升级后会为 `publishing.exposedServices` 中列出的 `api.<apex>`、`vm-exportproxy.<apex>` 和 `cdi-uploadproxy.<apex>` 启用透传，而 `api.<apex>` 上提供的唯一证书将是管理集群 kube-apiserver 自身的服务端证书。升级前必须确保该证书的 SAN 中包含 `api.<apex>`。从 ingress-nginx 迁移至 Gateway 的集群已满足此条件。
- 这三个平台透传监听器仅在发布租户上渲染。此前渲染过这些监听器的子租户将失去它们，同时失去手动附加到它们之上的所有 `TLSRoute`。
- 升级后，若现有 `TLSRoute` 的主机名没有任何透传监听器响应，该路由将保持未附加状态。请将其移除，或在 `TenantGateway` 上为其主机名声明一个 `tlsPassthroughListeners` 条目。
- 已移除的 HTTPS 监听器对应的 Certificate 会被删除，但其 TLS Secret 会保留在命名空间中，可手动清理。

详细信息（包括新的原生端口透传配置 `tlsPassthroughListeners`）请参阅 [Gateway API](/docs/v1.7/networking/gateway-api/)。

## 虚拟机

### 不可迁移虚拟机的驱逐策略

集群级 KubeVirt 驱逐策略从 `LiveMigrate` 变更为 `LiveMigrateIfPossible`。支持实时迁移的虚拟机在 Pod 被驱逐时仍会执行实时迁移。无法实时迁移的虚拟机（例如使用 ReadWriteOnce 磁盘，或直通了 GPU 或主机设备的虚拟机）将不再阻塞节点排空，而是会被关机，随后根据其 `runStrategy` 决定是否重新启动：`runStrategy: Always` 的虚拟机会自动恢复启动，而正常关机的 `RerunOnFailure`、`Manual` 或 `Once` 虚拟机则会保持关机状态直至手动启动。磁盘绑定在被排空节点上的虚拟机将保持停机，直到该节点恢复。此规则适用于所有通过 API 发起的驱逐操作，不仅限于节点排空。

运行中的虚拟机实例会保留创建时所用的策略，因此在升级前启动的不可迁移虚拟机仍会阻塞节点排空，直至其重启一次。如果所在节点需要排空，请在升级后重启此类虚拟机一次。此后，KubeVirt 升级会按每分钟 10 台的速率关闭不可迁移虚拟机以迁移至新版本。

### 声明式卷热插拔 {#declarative-volume-hotplug}

KubeVirt v1.9.0 使用 `DeclarativeHotplugVolumes` 取代已弃用的 `HotplugVolumes` 特性门控，且租户 Kubernetes 集群的 kubevirt-csi 驱动不再直接通过虚拟机实例执行卷热插拔。热插拔卷现在遵循 `VirtualMachine` spec：在首次调谐时，KubeVirt 会从运行中的虚拟机实例上卸载所有未列在 VM spec 中的热插拔卷。

平台迁移 59 会在该行为触发前将这些卷复制到 VM spec 中，因此租户 Kubernetes 集群的工作节点上的卷会保持挂载状态。这同时也会将此前仅挂载到虚拟机实例上而未持久化的卷变为永久卷：虚拟机重启后它仍会自动重新挂载，此后只能通过 VM 对象进行卸载。

`VMInstance` 不会保留该复制结果。其底层 VM 由 `VMInstance` 自身的发布渲染，而同一升级过程会将该发布切换至新 Chart，该发布会依据 `spec.disks` 重写 VM 的卷列表，导致 KubeVirt 从运行中的虚拟机卸载被复制的卷。如需保留此类卷，无论使用哪种变体，都必须在升级前先在客户机操作系统内卸载该卷、使用 `virtctl removevolume` 移除它，再将其添加到 `VMInstance` 的 `spec.disks` 中（该字段仅接受 `VMDisk` 名称）。在 v1.6.5 上，添加到 `spec.disks` 的磁盘要等到虚拟机下次重启时才会挂载，因为不会自动触发重启。这些步骤系根据 Chart 逻辑推导，尚未在运行中的虚拟机上实测。

在 `default` 变体上不会运行此迁移。升级此类集群前，请先列出受影响的卷：

```bash
kubectl get vm,vmi --all-namespaces --output json | jq --raw-output '
  ([.items[] | select(.kind == "VirtualMachine")
    | {key: "\(.metadata.namespace)/\(.metadata.name)", value: [.spec.template.spec.volumes[]?.name]}]
    | from_entries) as $vm
  | .items[] | select(.kind == "VirtualMachineInstance")
  | ([.metadata.ownerReferences[]? | select(.controller == true and .kind == "VirtualMachine" and (.apiVersion | startswith("kubevirt.io/"))) | .name][0]) as $owner
  | "\(.metadata.namespace)/\($owner)" as $key
  | select(.status.phase == "Running" and $owner != null and $vm[$key] != null)
  | .spec.volumes[]? | select(.dataVolume.hotpluggable == true or .persistentVolumeClaim.hotpluggable == true)
  | .name as $n | select($vm[$key] | index($n) | not)
  | "\($key) \($n)"'
```

如果输出为空，则说明不受影响。每一行输出都标明了一个虚拟机及其在升级时会被卸载的卷。请在升级前重新创建输出中列出的每个租户 Kubernetes 节点，使它们的卷以新方式挂载。对于名为 `vm-instance-<name>` 的 `VMInstance` 虚拟机，请按上述方法处理对应卷。

### 虚拟机磁盘 {#vm-disks}

在 v1.7 之前创建的 `vm-disk` 发布在平台升级期间会迁移至新 Chart；在 cozystack-controller 将新的就绪检查配置同步过去之前，helm-controller 会等待该磁盘的 DataVolume 就绪。由于 cozystack-controller 在 `cozystack.networking` Package（在 `isp-full` 和 `isp-full-generic` 上包含 Cilium 和 Kube-OVN）之后才升级，如果某个磁盘的导入任务仍在运行或永远无法完成，该发布可能会升级失败并占用一个 helm-controller 工作协程，直至配置同步完成后再重新尝试。新配置到达时已在运行中的尝试仍会耗尽其 10 分钟超时：在测试集群上这导致了两次失败的 10 分钟尝试（共约 20 分钟）。此后，无论导入是否完成，该发布都能正常升级。请在升级前等待正在运行的导入任务完成。运行 `kubectl get dv -A` 可查看所有 DataVolume 的状态。

当 CDI 尝试将黄金镜像克隆到不支持从任意节点远程访问卷的 LINSTOR StorageClass（例如节点本地存储类）时，新建磁盘操作现会被拒绝。此前，此类磁盘会无限期停留在 Pending 状态而不报错。请改用黄金镜像所在的 StorageClass，或由平台管理员在 kubevirt-cdi 包中将 CDI 的 `cloneStrategyOverride` 设为 `copy`。已存在的磁盘不受影响。

## 监控

容器日志现在仅保留 Kubernetes 元数据中的 Pod 名、命名空间和容器名。所有容器日志（包括平台命名空间中的日志）均移除了节点名（`host`）、标签、注解、Pod ID、容器镜像和容器 ID，因此需要更新依赖这些字段进行过滤的已保存日志查询和告警规则。

## 托管应用

### Redis

现在仅当创建 Redis 实例时同时指定 `external: true` 和 `tls.enabled: true`，才能将其暴露到集群外部。`cozystack-database-external-tls-policy` 准入策略会拒绝以下操作：创建未启用 TLS 的外部实例、为现有实例开启 `external`（无论其是否启用 TLS），以及在 `external` 开启时修改 `tls.enabled`。由于 TLS 状态在实例创建时即已固定，现有实例无法后补 TLS：如需通过 TLS 暴露现有实例，请使用这两个参数新建实例并将客户端迁移过去。

升级前已处于无 TLS 外部暴露状态的实例会继续正常运行且仍可编辑（`tls.enabled` 除外）。在同一次编辑中设置 `external: false` 可解除该冻结限制，但之后若要重新开启外部访问，只能通过创建新实例实现。

升级时，每个实例的 Sentinel Pod 会切换至与数据 Pod 相同的 Redis 镜像并滚动重启一次，数据 Pod 也会因新的指标导出器镜像滚动重启一次。

### PostgreSQL {#postgresql}

外部暴露的 PostgreSQL 实例现在默认拒绝未加密会话。新增的 `tls.required` 字段有三种状态：

- 未设置（默认）：跟随 `external`，即启用 `external: true` 的实例仅接受 TLS 会话；
- `true`：无论是否外部暴露，均仅接受 TLS 会话；
- `false`：不添加额外规则，照常接受明文会话。

该规则覆盖实例的所有客户端，包括集群内客户端。libpq 默认的 `sslmode=prefer` 本就会协商 TLS，因此仅显式使用 `sslmode=disable` 禁用 TLS 的客户端会被拒绝。升级前已外部暴露的实例在升级后将拒绝此类客户端；请更新客户端配置，或设置 `tls.required: false` 以继续接受它们。

内存限制低于 512Mi 且未显式配置 `shared_buffers` 的实例（`t1.nano` 预设和默认的 `t1.micro` 预设）现在会将 `shared_buffers` 设为内存上限的四分之一（`t1.micro` 为 64MB），而此前 PostgreSQL 使用其内置的 128MB。该设置生效需要重启，因此升级时 CloudNativePG 会先重启从副本，再原地重启主副本：写操作会暂停一次重启的时间，单副本实例在此期间不可用。已运行 v1.6.5 或更高版本的集群在该补丁版本中已应用此值，不会因此再次重启。如需自行安排重启时间，可在升级前设置 `postgresql.parameters.shared_buffers`。

除 `shared_buffers` 外，此次升级还会将 CloudNativePG Operator 从 1.28 升级至 1.30.0。在从 v1.6.5 升级的测试集群上，每个 PostgreSQL 实例均重启了一次，单副本实例在 Pod 重启期间不可用。尚未测试从 v1.6.4 或更早版本升级，在此类集群上实例还可能额外经历上述 `shared_buffers` 引起的重启。

### PostgreSQL 与 MariaDB 密码 {#postgresql-and-mariadb-passwords}

用户密码不再支持通过 values 设置：两个应用均移除了 `users.<name>.password`，所有密码（包括 MariaDB 的 `root` 账户）均自动生成并保存在 `<release>-credentials` Secret 中。升级时 Chart 会保留该 Secret 中已有的密码，因此现有登录不受影响。values 中遗留的 `password` 会被忽略并触发准入警告，但其原先设置的值在轮转前仍作为有效密码继续生效。从 Secret 读取用户密码：

```bash
kubectl get secret <release>-credentials -o json | jq -r '.data["user1"]' | base64 -d
```

升级后的 MariaDB 发布若缺失 `<release>-credentials` Secret，会拒绝渲染，而不会生成与数据库服务端不匹配的新密码。

在升级后的首次调谐中，PostgreSQL 发布将删除在 v1.6.x 期间已从 `users` 中移除但仍残留在数据库中的用户角色，并将这些角色拥有的对象移交给 `cozystack:orphaned` 角色。仍使用此类角色登录的客户端将失去访问权限。

### OpenSearch {#opensearch}

- 未设置过 `tls.issuer` 的外部暴露发布在升级后的首次调谐中，将从 Operator 的 CA 切换至按发布隔离的 cert-manager CA。这会触发集群滚动重启并将信任锚切换至发布给租户的新 CA（`opensearch-<name>.tenant-ca`），任何固定了旧 CA 的客户端都必须随之更新。如需继续使用 Operator 的 CA，请在升级前设置 `tls.issuer: operator`。
- 无论 `tls.issuer` 设置为何值，外部暴露发布的 external-dns 记录名称都会从集群内域名迁移至 `<release>.<tenant host>` 和 `<release>-dashboards.<tenant host>`。旧记录不会自动删除，需在 DNS 区域中手动清理。
- 启用 `dashboards.enabled` 时，应用名称长度上限为 41 个字符；同时启用 `external` 时上限为 32 个字符。名称超长的现有发布在升级后将停止渲染；请设置 `dashboards.enabled: false`，或以更短的名称重建应用以保留 Dashboards。
- 每个 OpenSearch 集群在升级时都会滚动重启一次。
- 存储了 `version: null` 的发布在升级后会渲染失败，而不再回退至 `v2`（尽管 API 读回时仍显示为 `v2`）。请在升级前为其显式设置 `version`。
- 在 `networking.clusterDomain` 不是 `cluster.local`（包括默认值 `cozy.local`）的集群上，v1.6.x 创建的实例会保留旧的 `<release>-securityconfig-update` Job，该 Job 指向在此环境中无法解析的 `.svc.cluster.local` 主机名。Operator 会将该 Job 留在原地：在测试集群上它最终以 `BackoffLimitExceeded` 进入 `Failed` 状态，且不会生成新 Job。删除该 Job 后，Operator 在 3 秒后创建了指向平台集群域名的新 Job 并成功连接到集群。但尚未确认该实例随后是否完成全部初始化。

### FoundationDB {#foundationdb}

FoundationDB 发布现在通过 `version` 选择版本线（默认 `v7.3` 或 `v7.4`），具体补丁版本由平台锁定：`v7.3` 部署 7.3.63，`v7.4` 部署 7.4.1。`cluster.version` 不再决定实际部署的版本。

- 平台迁移 60 会从 `cluster.version` 迁移每个发布的版本线。运行同一版本线其他补丁版本的集群会被切换到平台锁定的补丁版本（包括向下调整）：在测试集群上，一个 7.3.69 集群被切换到了 7.3.63，而迁移注解中的记录是唯一的持久提示。升级前，请运行 `kubectl get foundationdbclusters.apps.foundationdb.org -A` 检查每个集群 `VERSION` 列中正在运行的补丁版本。
- FoundationDB Operator 不再内置 7.1 客户端，因此无法管理或升级运行 FoundationDB 7.1.x 的集群。升级平台前，请通过其 `cluster.version` 字段将所有此类集群升级至 7.3。无论 `version` 设置为何，`cluster.version` 仍指向 7.1 的发布在渲染时都会被拒绝，导致该发布停留在旧修订版本、集群停留在 Operator 已无法升级的 7.1 上。
- `cluster.version` 与 `version` 处于不同版本线的发布在渲染时会被拒绝，并报错列出两者。
- 在 `default` 变体上不会运行迁移 60。升级此类集群前，请手动为每个 FoundationDB 集群将 `version` 设为当前运行的版本线。

### 镜像覆盖 {#image-overrides}

Kubernetes、KubernetesNodes 和 OpenSearch Chart 不再读取镜像覆盖字段：包括 `Kubernetes` 的 `images.kubectl`、`images.waitForKubeconfig` 和 `images.talosCsrSigner`，`KubernetesNodes` 的 `images.kubectl`，以及 `OpenSearch` 的 `images.opensearch`。它们统一使用平台自带的镜像。仍存有这些字段的发布会将值保留在资源中，Chart 会直接忽略，且 API 不会给出警告。迁移 60 会在其注解中列出这些发布。

首次调谐时，OpenSearch 节点会切换至其选定版本对应的镜像，镜像发生变化的 Kubernetes 组件则会重启。升级前，请检查所有运行自定义镜像的 OpenSearch 发布：如果其运行的 OpenSearch 版本高于 `version` 字段映射的版本，切回平台镜像可能导致节点无法读取现有数据。离线（air-gapped）安装环境需要在管理集群节点上配置 `docker.io` 和 `ghcr.io` 的镜像仓库代理。

### Kafka 迁移至 KRaft {#kafka-moves-to-kraft}

Kafka 应用现在以 KRaft 模式运行 Kafka，现有基于 ZooKeeper 的实例会在首次升级到新 Chart 时自动原地迁移。迁移任务以 `<release>-kafka-migration` Job 的形式在实例所在命名空间内运行，可通过以下命令跟踪进度：

```bash
kubectl logs -n <namespace> job/<release>-kafka-migration
```

请为每个实例预留最长数小时的维护窗口：迁移会滚动重启 broker，且当多个基于 ZooKeeper 的实例共享同一命名空间时，它们会依次串行迁移。集群一旦越过 `PreKRaft` 状态，迁移便不可逆转，之后切勿降级 Kafka 应用或平台。

此版本是升级路径上的必经版本：请确保所有 Kafka 实例都在 v1.7 上完成向 KRaft 的迁移后再继续升级到更高版本，因为后续的 Strimzi 版本将不再支持从 ZooKeeper 迁移。该应用还新增了 `version` 字段，默认为 `v3.9`。

### SeaweedFS 卷大小上限 {#seaweedfs-volume-size-limit}

新创建的 SeaweedFS 实例默认使用 `master.volumeSizeLimitMB: 400` 而非 1000，且在 `replicationFactor: 2` 下存储桶每次扩容 3 个卷而非 6 个卷。在已存有数据的实例上调低该上限，会导致所有卷均已超过新上限的存储桶停止写入（直至能够扩容），因此现有实例会保留 1000：

- 在除 `default` 外的所有变体上，平台迁移 57 会为每个未设置有效值的实例写入 `master.volumeSizeLimitMB: 1000`。
- 已将该值设为 1 至 30000 之间整数的实例会保留其原值。旧版 Chart 忽略了该值，因此它将在升级后正式生效。
- 在 `default` 变体上不会自动写入该值，所有未设置该值的实例都会降至 400。升级前，请运行以下命令自行执行迁移脚本的相同操作：

```sh
kubectl get helmreleases.helm.toolkit.fluxcd.io -A -o json \
  -l apps.cozystack.io/application.kind=SeaweedFS,apps.cozystack.io/application.group=apps.cozystack.io \
  | jq -r '"instances \(.items | length)",
      (.items[] | "\(.metadata.namespace) \(.metadata.name)" as $id | .spec.values as $s
       | [(.spec.valuesFrom // [])[] | select(. != {kind: "Secret", name: "cozystack-values"})] as $extra
       | (if $extra != [] then "valuesfrom \($id) \($extra | tojson)" else empty end),
         (if $s != null and ($s | type) != "object" then "unreadable \($id) \($s | tojson)", "pin \($id)"
          elif $s.master != null and ($s.master | type) != "object" then "unrenderable \($id) \($s.master | tojson)"
          else $s.master.volumeSizeLimitMB as $v
          | select(($v | type) != "number" or $v != ($v | floor) or $v < 1 or $v > 30000)
          | "pin \($id)" end)),
      "complete \(.items | length)"' \
  | while read -r what ns name detail; do
      case "$what" in
        pin) ;;
        instances|complete) echo "$what $ns"; continue ;;
        *) echo "$what $ns $name $detail"; continue ;;
      esac
      echo "pinning $ns/$name"
      kubectl -n "$ns" patch helmreleases.helm.toolkit.fluxcd.io "$name" --type=merge \
        -p '{"spec":{"values":{"master":{"volumeSizeLimitMB":1000}}}}' </dev/null \
        || { echo "stopped: patching $ns/$name failed"; break; }
    done
```

最后一行必须输出 `complete` 且数字与第一行一致。如果缺少该行或出现 `stopped` 行，说明该位置之后的发布既未被列出也未被固定：请先修复原因后重新运行。之后再运行第二次，确保不再输出任何 `pinning` 行。输出 `unrenderable` 表示该发布的 `master` 字段不是对象（任何 Chart 都无法渲染），请在修复该字段的同一次编辑中一并设置 `volumeSizeLimitMB`。请按上述命令直接 patch HelmRelease（而非 SeaweedFS 资源），确保只写入这一个键。

如需在存有数据的实例上安全调低卷大小上限，完整检查步骤请参阅 [SeaweedFS 卷大小上限：在现有实例上调低上限](https://github.com/cozystack/cozystack/blob/main/docs/operations/seaweedfs-lowering-the-volume-size-limit.md)。

### HTTPCache {#httpcache}

HTTPCache 应用已从应用目录中移除，无法再创建新实例。其 PackageSource（`cozystack.http-cache-application`）不再属于平台发布的一部分，因此升级会将其裁剪，并一并删除其拥有的 ArtifactGenerator 和两个 ExternalArtifact。它们是 `cozy-system` 中 `http-cache-rd` 以及所有租户 `http-cache-<name>` 发布的 Chart 源。如果不加处理，这些发布将永久停留在 `Ready=False`：尽管其 Pod 仍继续提供服务，但每个实例都会显示未就绪，且运行监控代理的集群会触发 `HelmReleaseNotReady` 告警。

- 在除 `default` 外的所有变体上，平台迁移 58 会自动处理此问题。在运行着实例的集群上，它会将该应用冻结在集群当前正在使用的 packages 制品上：现有实例继续运行且仍可管理，但不再接收任何后续更新（包括安全修复）。在没有任何实例的集群上，迁移会直接从平台中移除该应用。
- 在 `default` 变体上不会自动处理。升级此类集群前，请在 `cozystack-packages` 仍解析到当前集群运行版本时，手动执行以下命令完成相同步骤。

首先列出所有 HTTPCache 发布。命令同时按 Chart 引用和应用标签筛选，因此即便 Chart 引用从未被重写也能查到：

```bash
kubectl get helmreleases.helm.toolkit.fluxcd.io --all-namespaces -o json \
  | jq -r '.items[]
      | select(.spec.chartRef.name == "cozystack-http-cache-application-default-http-cache"
            or .metadata.labels["apps.cozystack.io/application.kind"] == "HTTPCache")
      | "\(.metadata.namespace)/\(.metadata.name)"'
```

如果输出为空，请按以下顺序从平台移除该应用：第一条命令会等待 Package 彻底删除，防止正在进行的调谐重新创建后续命令要删除的资源。在从未安装过该应用的集群上，这些命令不会造成任何更改。

```bash
kubectl delete packages.cozystack.io cozystack.http-cache-application --ignore-not-found
kubectl -n cozy-system delete helmreleases.helm.toolkit.fluxcd.io http-cache-rd --ignore-not-found --wait=false
kubectl delete applicationdefinitions.cozystack.io http-cache --ignore-not-found
kubectl -n cozy-system delete secret -l owner=helm,name=http-cache-rd --ignore-not-found
```

如果现有实例已不再需要，可以先在执行检查前将其删除，使集群走上述移除路径而非冻结路径。

否则，请执行冻结步骤。由于后续命令需要传递摘要值（digest），请在同一个 shell 会话中依次运行。首先读取 `cozystack-packages` 当前解析到的清单摘要：

```bash
src=$(kubectl -n cozy-system get ocirepositories.source.toolkit.fluxcd.io cozystack-packages -o json)
digest=$(printf '%s' "$src" | jq -r '
  .spec.ref.digest
    // ((.status.artifact.revision // "") | capture("@(?<d>sha256:[0-9a-f]{64})$").d)
    // empty')
echo "$digest"
```

命令必须输出 `sha256:` 后跟 64 位十六进制字符。如果输出为空，说明 `cozystack-packages` 既没有 digest 引用也没有已解析的制品修订版，无法执行冻结：请待其就绪后再继续。此外，冻结操作假设 `cozystack-packages` 已固定到确切版本，因为原地重指的浮动标签可能会固定到不再包含该 Chart 的制品。

随后创建冻结源、将应用指向该源，并保留实例所有者的访问权限：

```bash
printf '%s' "$src" | jq --arg name cozystack-packages-http-cache --arg digest "$digest" '
  {
    apiVersion: .apiVersion,
    kind: .kind,
    metadata: {
      name: $name,
      namespace: .metadata.namespace,
      labels: { "platform.cozystack.io/no-delete": "true" },
      annotations: { "platform.cozystack.io/frozen": "http-cache" }
    },
    spec: (.spec | .ref = { digest: $digest })
  }' | kubectl apply --filename -

kubectl patch packagesources.cozystack.io cozystack.http-cache-application --type=merge \
  -p '{"metadata":{"annotations":{"helm.sh/resource-policy":"keep","meta.helm.sh/release-name":null,"meta.helm.sh/release-namespace":null},"labels":{"app.kubernetes.io/managed-by":null}},"spec":{"sourceRef":{"name":"cozystack-packages-http-cache"}}}'

kubectl patch packages.cozystack.io cozystack.http-cache-application --type=merge \
  -p '{"metadata":{"annotations":{"meta.helm.sh/release-name":null,"meta.helm.sh/release-namespace":null},"labels":{"app.kubernetes.io/managed-by":null}}}'

kubectl apply --filename - <<'YAML'
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: cozy:tenant:admin:http-cache-frozen
  labels:
    rbac.cozystack.io/aggregate-to-tenant-admin: "true"
    platform.cozystack.io/no-delete: "true"
  annotations:
    platform.cozystack.io/frozen: http-cache
rules:
- apiGroups: ["apps.cozystack.io"]
  resources: ["httpcaches"]
  verbs: ["create", "update", "patch", "delete"]
YAML
```

第一条命令会创建固定到该摘要的 `cozystack-packages` 副本 `cozystack-packages-http-cache`，它保留原对象的镜像仓库、拉取 Secret 和校验配置，且不带 ownerReference 或 Helm 元数据，因此不会被调谐或裁剪。两条 patch 命令将 PackageSource 指向该副本，并将 PackageSource 与 Package 从平台发布中分离，防止升级时被裁剪。ClusterRole 则确保在 v1.7 将 `httpcaches` 从 `cozy:tenant:admin:base` 移除后，实例所有者仍能修改和删除实例。升级完成后，`http-cache-rd` 以及第一步列出的所有发布均将保持 `Ready` 状态。

### 其他细微变更 {#smaller-changes}

- **虚拟机实例。** `resources.cpu` 和 `resources.sockets` 必须为正整数，`resources.memory` 至少为 `1M`。诸如 `500m`、`1.5` 或 `0` 这样的值现在会导致发布渲染失败；已包含此类值的发布在下一次升级时会报错（如 `resources.cpu (500m) must be a positive whole number, such as 2`）直至修正。此前被解析为 1 核的 `1e1` 或 `2.` 现将按其字面数值分配核心数。
- **应用定义。** `ApplicationDefinition.spec.release.prefix` 必须匹配 `^[a-z0-9-]*$`。前缀包含点号或其他字符的定义在创建时会被拒绝，请检查来自外部应用仓库的定义。
- **RabbitMQ 和 Redis TLS** 为新增功能且默认关闭；在实例上手动启用 TLS 之前，升级不会产生任何影响。
- **Keycloak 领域名称。** 现可通过 `authentication.oidc.realmName` 配置，默认为 `cozy`。请仅在安装时设置；参见[平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/)。
- **Pod 滚动重启。** 除上述滚动更新外，所有 Kafka 集群会因 JVM 环境变更滚动重启一次；SeaweedFS 的 master、volume、filer 和 S3 组件会切换至修复后的镜像；`kube-multus` DaemonSet 会因资源配置更新逐节点滚动重启；LINSTOR 控制器与 satellite Pod 会切换至重新构建的 `piraeus-server` 镜像。
