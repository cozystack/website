---
title: 使用 Talm 引导 Cozystack 集群
linkTitle: Talm
description: '`talm` 是由 Cozystack 开发者编写并针对 Cozystack 部署优化的声明式 CLI 工具。<br> 推荐用于基础设施即代码和 GitOps 场景。'
weight: 5
aliases:
- /docs/v1.7/operations/talos/configuration/talm
- /docs/v1.7/talos/bootstrap/talm
- /docs/v1.7/talos/configuration/talm
source_digest: sha256:73f2dd5ed30c18d2e4c35e574cbba445c23b84872778bc6061b4bc8652a9cf71
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何使用 Talm 在 Talos Linux 集群上安装和配置 Kubernetes。
完成本指南后，你将获得一个可用于安装 Cozystack 的 Kubernetes 集群。

[Talm](https://github.com/cozystack/talm) 是一款类似 Helm 的工具，用于对 Talos Linux 进行声明式配置管理。
Talm 由 Ænix 创建，旨在为集群管理提供更具声明性和可定制性的配置能力。
Talm 内置了适用于 Cozystack 的预置模板。

## 前置条件

开始本指南前，你应在多个节点上[安装 Talos Linux](/docs/v1.7/install/talos/)，但尚未对其进行初始化（引导）。
这些节点应属于同一子网，或具有公网 IP。

本指南使用以下示例：集群节点位于子网 `192.168.123.0/24` 中，IP 地址如下：

- `node1`：私网 `192.168.123.11` 或公网 `12.34.56.101`。
- `node2`：私网 `192.168.123.12` 或公网 `12.34.56.102`。
- `node3`：私网 `192.168.123.13` 或公网 `12.34.56.103`。

公网 IP 为可选项。
使用 Talm 安装的唯一前提是能够访问这些节点：无论是直接访问，还是通过 VPN、堡垒机或其他方式。
本指南在常规示例中默认使用私网 IP，并在仅适用于公网 IP 配置的说明和示例中使用公网 IP。

如果使用 DHCP，你可能不清楚节点在私有子网中分配到的 IP 地址。
运行 Talos Linux 的节点会在[端口 `50000` 上暴露 Talos API](https://www.talos.dev/{{< version-pin "talos_minor" >}}/learn-more/talos-network-connectivity/)。
可以使用 `nmap` 并指定网络掩码（本例中为 `192.168.123.0/24`）来查找这些节点：

```bash
nmap -Pn -n -p 50000 192.168.123.0/24 -vv | grep 'Discovered'
```

示例输出：

```console
Discovered open port 50000/tcp on 192.168.123.11
Discovered open port 50000/tcp on 192.168.123.12
Discovered open port 50000/tcp on 192.168.123.13
```


## 1. 安装依赖

本指南需要安装以下工具：

-   **Talm**。
    下载并运行安装脚本以获取适用于当前平台的最新版本：
    
    ```bash
    curl -sSL https://github.com/cozystack/talm/raw/refs/heads/main/hack/install.sh | sh -s
    ```
    Talm 提供适用于 Linux、macOS 和 Windows（均支持 AMD 和 ARM 架构）的预编译二进制文件。
    你也可以[从 GitHub 下载二进制文件](https://github.com/cozystack/talm/releases)或[从源码构建 Talm](https://github.com/cozystack/talm)。
    

-   **talosctl** 可通过 Homebrew 软件包安装：

    ```bash
    brew install siderolabs/tap/talosctl
    ```

    更多安装方式请参见 [`talosctl` 安装指南](https://www.talos.dev/{{< version-pin "talos_minor" >}}/talos-guides/install/talosctl/)。

## 2. 初始化集群配置

第一步是初始化配置模板，并提供用于渲染模板的配置值。


### 2.1 初始化配置

首先使用 `cozystack` 预设为新集群初始化配置：

```bash
mkdir -p cozystack-cluster
cd cozystack-cluster
talm init --preset cozystack --name mycluster
```

项目结构与普通 Helm Chart 大致相同：

- `charts` ——包含通用库 Chart 的目录，其中提供用于从 Talos Linux 查询信息的函数。
- `Chart.yaml` ——包含项目通用信息的文件；Chart 名称将用作新建集群的名称。
- `templates` ——用于定义配置生成模板的目录。
- `secrets.yaml` ——包含集群密钥的文件。
- `secrets.encrypted.yaml`、`talosconfig.encrypted` ——使用 `talm.key` 生成的加密副本（请将这两个文件提交到 git，而非明文文件）。
- `talm.key` ——项目本地的 age 密钥，用于加密和解密。请妥善备份；一旦丢失，加密文件将无法再打开。
- `values.yaml` ——用于向模板提供参数的通用值文件。
- `.talm-preset.lock` ——由工具维护的文件，记录初始化时的预设名称及其内容哈希；用于在 talm 二进制升级后检测预设漂移。请将其提交到 git，以便团队共享同一基线。
- `nodes` ——可选目录，用于描述和存放为各个节点生成的配置。

#### 可用预设

`talm` 内置两个预设：

- `cozystack` ——本指南使用的生产级预设。
- `talm` ——极简库 Chart，面向希望在此基础上构建自定义预设的高级用户。

通过 `-p` / `--preset` 指定预设名称。

#### `talm init` 参数参考

运行 `talm init -h` 可查看完整参数列表。按模式分类如下：

**创建新项目（默认模式）：**

- `-p, --preset <name>` ——用于生成文件的预设。
- `-N, --name <cluster-name>` ——集群名称。
- `--endpoints <list>` ——Talos API 端点（以逗号分隔），写入 `talosconfig.contexts.<name>.endpoints` 供 talosctl 客户端使用。参见下文“端点参数：talosctl 客户端与 Kubernetes 控制平面”。
- `--cluster-endpoint <url>` ——写入 `values.yaml::endpoint` 的 Kubernetes 控制平面 URL（例如 `https://<vip>:6443`）。在初始化时会校验协议、主机和端口。
- `--image <ref>` ——覆盖写入预设 `values.yaml` 中的 Talos 安装器镜像（例如 `factory.talos.dev/installer/<sha256>:<version>`）。
- `--talos-version <ver>` ——用于向后兼容模板渲染的目标 Talos 契约版本（例如 `v1.12`）。
- `--force` ——直接覆盖现有文件而不提示。

##### 端点参数：talosctl 客户端与 Kubernetes 控制平面

在 talm 项目中，“endpoint”一词对应两个不同的概念：

- **`talosconfig.contexts.<name>.endpoints`** ——talosctl 客户端用于访问 Talos API 的 `host[:port]` 列表，由 `--endpoints`（复数，逗号分隔列表）填充。
- **`values.yaml::endpoint`** ——包含协议、主机和端口的单个 URL，Chart 会将其渲染到每个节点 MachineConfig 的 `cluster.controlPlane.endpoint` 中，供 kubelet 和 kube-proxy 连接。由 `--cluster-endpoint`（单数，完整 URL）填充。

当 `--endpoints` 仅提供一个值时，由于单目标场景不存在歧义，init 会自动推导出 `values.yaml::endpoint` 为 `https://<that>:6443`。传入多个端点时则绝不会自动推导（随意选取一个节点会隐式将集群可用性与该节点绑定）——此时请显式传入 `--cluster-endpoint`，或稍后手动填写 `values.yaml::endpoint`。若该字段留空，init 流程会在结束时输出提示。

**将现有项目更新到最新的内置库 Chart：**

- `-u, --update` ——从 talm 二进制中重新提取 `charts/talm/` 及其他由预设附带的文件。必须指定 `--preset`，无需指定 `--name`。
- `--force` ——自动接受所有预设模板变更，包括下文所述的 `Chart.yaml` 和 `values.yaml` 覆盖操作。

`--update` 会重写由预设附带的文件：直接覆盖 `charts/talm/`，并对 `Chart.yaml`、`values.yaml` 和 `templates/` 逐文件提示确认（传入 `--force` 则自动接受）。`secrets.yaml` 和 `nodes/` 不属于预设附带文件，因此会保持原样。

**就地管理加密密钥：**

- `-e, --encrypt` ——将 `secrets.yaml` / `talosconfig` / `kubeconfig` 加密为对应的 `.encrypted` 文件。需要 `talm.key`。
- `-d, --decrypt` ——执行上述操作的逆过程。不需要 `--preset` 或 `--name`。

#### 更新到新版 Talm

当新版 talm 附带更新的内置库 Chart 时，可按如下方式就地刷新项目：

```bash
cd cozystack-cluster
talm init --update --preset cozystack          # interactive: prompts for each preset-template diff
talm init --update --preset cozystack --force  # non-interactive: auto-accept all diffs
```

`--update` 会精确同步项目内嵌的 `charts/talm/`——新库不再包含的文件（或 `.DS_Store` 等多余文件）会被清理——并更新 `.talm-preset.lock` 中的预设基线。

talm v0.35.0 改变了 `templateOptions.kubernetesVersion` 留空时的语义。当 `talosVersion` 为 v1.13 或更早版本时，即使 `Chart.yaml` 中该键为空，配置仍能正常渲染，但 talm 不再自行代入默认的 Kubernetes 版本：它不会为 kubelet、kube-proxy 或控制平面组件生成镜像字段，而是交由 Talos 自行选择版本，同时 talm 会在 stderr 中打印一条警告说明此行为。请在 `Chart.yaml` 中将 `templateOptions.kubernetesVersion` 固定为集群实际运行的版本。切勿为了实现这一点而将 `templateOptions.talosVersion` 提高到 v1.13 以上：超过该契约版本后，Talos 会将 Kubernetes 设置保存在独立文档中，而 v0.35.0 的 Chart 并不会生成这些文档，无论是否固定 `kubernetesVersion`，渲染都会中止——在 `cozystack` 预设上，控制平面节点甚至会更早地在预设的 `machine.nodeLabels` 补丁处报错中止，因为该标签在同一契约版本中已移出 `v1alpha1`。各键值的具体选择逻辑请参见 [Talos 版本与输出格式](https://talm.cozystack.io/configuration/talos-versions/)。

`--update` 可能会清除这些固定配置。使用 `--force` 或接受某文件的覆盖提示时，它会直接使用预设重写 `Chart.yaml`、`values.yaml` 和 `templates/` 而不展示 diff；对于 `Chart.yaml`，只有 Chart `name` 会保留，其 `version` 会被改写为当前运行的 talm 版本号。其余所有键都会恢复为预设默认值：包括两个版本固定字段、`valueFiles`、应用超时时间以及任何已固定的 `certFingerprints`。预设未附带的键会被直接删除，`strictCharts` 也在其列，从而导致 Chart 漂移检查悄悄退回为仅发出警告。`values.yaml` 也会以同样方式被重置：空的 `endpoint` 会导致下一次渲染失败，而空的 `floatingIP` 不会报错——渲染结果只是不再包含 VIP，据此重新生成的节点文件同样不会带有 VIP。`image` 也会在不报错且无警告的情况下恢复为预设自带的安装器镜像（talm v0.35.0 中为 `v1.12.6`），而除非显式传入 `--image`，否则 `talm upgrade` 会从 `values.yaml` 读取目标镜像：如果你的节点运行的 Talos 版本高于预设版本，下次升级反而会将其降级。请务必在升级前恢复固定的 `image`。建议将这两个文件纳入 git 版本管理，并在每次执行 `--update` 后仔细比对 diff。

#### Chart 漂移检测（Talm v0.32+）

渲染命令始终读取项目本地的 `charts/talm/` 副本，而非二进制内置的 Chart，因此升级 talm 二进制并不会自动修改你的项目——本地内嵌的 Chart 可能会在不知不觉中过时。talm 的正式发布版本会对此进行检测，并针对两项独立信号在 stderr 输出非致命的 `WARN:` 提示：

- **库漂移（Library drift）**：本地内嵌的 `charts/talm/` 与二进制内置副本内容不一致。纯版本号标记差异不会触发告警；实际内容差异会列出部分差异路径样本（`modified:` / `extra:` / `missing:`）。
- **预设漂移（Preset drift）**：二进制附带的预设新于初始化时固定在 `.talm-preset.lock` 中的基线。你对 `templates/` 所做的自定义修改绝不会被报告为漂移——比对的是二进制内置预设与基线，而非二进制与项目文件。

这两类警告都会指向上述修复命令。若希望将警告升级为硬性错误（退出码 1，例如在 CI 中），可在 `Chart.yaml` 中设置 `strictCharts: true` 让整个团队继承，或在单次运行时传入 `--strict-charts`。在严格模式下，无法验证的基线（如 `.talm-preset.lock` 损坏或被删除、`charts/talm/` 不可读）同样会阻断执行，因此删除基线文件无法绕过检查；在非严格模式下，这类故障会降级为警告，而在引入基线锁定机制之前创建的旧项目则保持静默。

#### 加密 / 解密往返操作

加密副本用于提交到 git，明文副本供 `talm` 读取。使用以下命令在两者之间转换：

```bash
talm init --encrypt   # secrets.yaml -> secrets.encrypted.yaml; talosconfig -> talosconfig.encrypted
talm init --decrypt   # reverse — does not require --preset or --name
```

一旦丢失 `talm.key` 文件，加密副本将无法读取，因此请务必通过带外方式备份该密钥。当对缺少 `talm.key` 的项目运行 `talm init --decrypt` 时，talm 会在错误提示中列出两种恢复路径：恢复备份的密钥，或重新运行 `talm init` 重新生成（并明确警告重新生成会写入全新密钥，导致旧的 `secrets.encrypted.yaml` 在没有原密钥的情况下无法解密）。


### 2.2. 编辑配置值与模板

Talm 的强大之处在于模板化能力。
有多个源文件用于存放配置值和模板，可根据需要编辑：`Chart.yaml`、`values.yaml` 以及 `templates/*`。
Talm 利用这些配置值和模板为集群中的所有节点（包括控制平面节点和工作节点）生成 Talos 配置。

所有经常变动的配置值都位于 `values.yaml` 中：

```yaml
## Used to access the cluster's control plane
endpoint: "https://192.168.100.10:6443"
## Cozystack API cluster domain — used by services and tenant K8s clusters to access the management cluster
clusterDomain: cozy.local
## Floating IP — should be an unused IP in the same subnet as nodes
floatingIP: 192.168.100.10
## Talos source image: pinned to the version that ships with the current Cozystack release
## https://github.com/cozystack/cozystack/pkgs/container/cozystack%2Ftalos
image: "ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}"
## Pod subnet — used to assign IPs to pods
podSubnets:
- 10.244.0.0/16
## Service subnet — used to assign IPs to services
serviceSubnets:
- 10.96.0.0/16
## Subnet with node IPs
advertisedSubnets:
- 192.168.100.0/24
## Add OIDC issuer URL to enable OIDC — see comments below.
oidcIssuerUrl: ""
certSANs: []
```

此步骤无需填写具体节点的 IP。
稍后在生成节点配置文件时再提供节点 IP。

#### 扩展渲染后的 Talos 配置（Talm v0.30+）

`cozystack` 预设为 `machine.kernel.modules`、`machine.sysctls`、`machine.kubelet.extraConfig` 和 `machine.files` 内置了一组精选默认值。如果希望在不分叉（fork）Chart 的情况下向这些部分追加配置，可以使用以下四个 `extra*` 配置键：

| 键 | 类型 | 在 `cozystack` 预设中的语义 |
| --- | --- | --- |
| `extraKernelModules` | list | 追加到内置模块列表（`openvswitch`、`drbd`、`zfs`、`spl`、`vfio_pci`、`vfio_iommu_type1`）之后。每个条目均为一个 Talos 内核模块规格。 |
| `extraKubeletExtraArgs` | map | 合并到预设的 `cpuManagerPolicy: static`、`maxPods: 512` 之后的 `kubelet.extraConfig` 中。自定义键不得与内置键冲突——yaml.v3 在解码时会拒绝重复的 map 键，因此发生冲突会导致渲染失败并精准指出冲突的键。如需修改默认值，请分叉预设。 |
| `extraSysctls` | map | 合并到预设内置条目之后的 `machine.sysctls` 中；内置条目包括 `gc_thresh1/2/3` ARP 缓存大小、始终启用的 DRBD/LINSTOR 调优参数（`tcp_orphan_retries`、`tcp_fin_timeout`、`netdev_max_backlog`、`netdev_budget`、`netdev_budget_usecs`）、`vm.nr_hugepages`（若已配置），以及启用 `tcpKeepaliveTuning` 时的 `tcp_keepalive_*` 三元组。这些条目均由预设托管，适用与 `extraKubeletExtraArgs` 相同的“冲突即渲染失败”规则。值必须为 YAML 字符串（即使是数值型 sysctl，Talos 也要求传入字符串）。 |
| `extraMachineFiles` | list | 追加到预设的 CRI 自定义配置和 `lvm.conf` 条目之后。Talos 在应用时会拒绝重复的 `path:`。 |

`values.yaml` 扩展示例：

```yaml
extraKernelModules:
  - name: nf_conntrack
extraKubeletExtraArgs:
  feature-gates: "NodeSwap=true"
extraSysctls:
  net.core.somaxconn: "65535"
extraMachineFiles:
  - path: /etc/example.conf
    op: create
    content: "hello = world"
```

`generic` 预设在这些配置段中不附带任何默认值——仅当对应的 `extra*` 键非空时才会输出对应配置块。

除 `extra*` 扩展点外，`cozystack` 预设还暴露了三个无需分叉 Chart 即可调整的精选调优开关：

| 键 | 默认值 | 作用 |
| --- | --- | --- |
| `tcpKeepaliveTuning` | `false` | 设为 `true` 时，会向 `machine.sysctls` 添加 `net.ipv4.tcp_keepalive_time=600` / `intvl=10` / `probes=6`，使空闲死连接在约 660 s 内被回收，而非内核默认的约 2 小时。这些 sysctl 作用于整个内核——会影响节点上所有长连接空闲 TCP 会话的故障检测，而不仅仅是 DRBD——因此默认为按需开启。DRBD 本身已通过协议级 ping 在数秒内检测对端失效，除非明确需要在全节点范围内加快空闲死连接检测，否则保持关闭即可。 |
| `etcd.quotaBackendBytes` | `"8589934592"`（8 GiB） | etcd 后端数据库大小上限，仅在控制平面节点上渲染为 `cluster.etcd.extraArgs.quota-backend-bytes`。该值调高了 etcd 默认的 2 GiB 上限，避免以 LINSTOR 为主的控制平面在存放大量 DRBD 资源 CRD 时触发 NOSPACE 告警。这只是上限而非预留空间：较小的数据库依然只占用实际空间，不会额外消耗内存或磁盘。将其设为 `""` 可回退到 etcd 内置默认值。该参数控制数据库总大小，而非单个对象大小——单对象写入仍受限于 kube-apiserver 固定的 3 MiB 请求体上限，且该限制不可配置。 |
| `zfs.exportOnShutdown` | `false` | 设为 `false` 时，会为 `zfs-service` 输出一个包含 `ZFS_EXPORT_TIMEOUT=0` 的 `ExtensionServiceConfig`，使 ZFS 扩展在关机时不导出存储池，而在下次启动时通过 `zpool import -fal` 重新导入。下文将说明何时应将其设为 `true`。 |

上表 `extraSysctls` 一行中列出的五个始终启用的 DRBD/LINSTOR sysctl 在 `cozystack` 预设中会无条件启用——它们用于缓解 DRBD 重连风暴下出现的 TCP 端口耗尽问题，在 `generic` 预设中没有对应配置。

#### 关机时的 ZFS 存储池导出（Talm v0.36+）

ZFS 扩展默认会在节点关机时运行 `zpool export -a`。当 DRBD 仍占用 zvol 时，导出操作会在内核中阻塞且无法被终止，导致节点在每次重启、升级和重置时都卡在 `rebooting` 状态，直到强制断电重启。因此 `cozystack` 预设默认关闭该导出操作。

默认设置适用于构建在裸盘或分区上的存储池，这也是 Cozystack 的标准布局。构建在 zvol 之上的 LUKS（即 LINSTOR LUKS 层）和原生 ZFS 加密同样在存储池底层使用裸盘，因此也完全适用此默认设置。

仅在以下两种情况下需要将 `zfs.exportOnShutdown` 设为 `true`：

- 存储池构建在 dm-crypt/LUKS 设备之上。若不导出存储池，`cryptsetup close` 在关机时将无法释放设备。采用此类布局时，请在每次重启前按以下步骤在节点上停止 DRBD。
- 多台主机可以同时导入该存储池，例如通过共享 SAN 或多路径存储。导出存储池可防止其被重复导入。

该设置在 Talos v1.13.4 及更高版本中生效（从该版本起 ZFS 扩展会读取 `ZFS_EXPORT_TIMEOUT`）。Talos v1.13.0 至 v1.13.3 始终执行导出，因此在这些版本上该文档不会产生效果：请升级至 v1.13.4 或更高版本，或在每次重启前按以下步骤手动停止 DRBD。更早的版本则完全不会执行导出。

若要保留导出功能并使用自定义超时时间，请将 `zfs.exportOnShutdown` 设为 `true` 并自行添加 `zfs-service` 文档。直接在节点文件中放置 `ZFS_EXPORT_TIMEOUT` 会追加在预设条目旁，而非替换它。

由 `talm template` 生成的节点文件会包含渲染后的 `zfs-service` 文档，且 `talm apply` 会将其合并覆盖在 Chart 之上。将配置切换为 `true` 后，请从每个节点文件中删除该文档或重新生成节点文件，否则导出功能仍会保持禁用状态。

##### 运行中集群的一次性重启操作

现有项目只有在更新预设模板后才会获得该文档：升级 talm 二进制后运行 `talm init --update --preset cozystack`，审查模板 diff，然后对每个节点执行 `talm apply`。无需修改 `values.yaml`，因为缺少 `zfs` 键即代表使用默认值。

正在运行的 `zfs-service` 会沿用其启动时的环境变量。在当前运行 Talos v1.13.0 或更高版本的节点上，应用更改后的第一次重启（包括 `talm upgrade` 触发的重启）仍会执行导出并可能卡死。运行更早 Talos 版本的节点不会执行导出，因此其首次重启是安全的。针对这一次重启，请逐台对受影响的节点执行以下操作：

1. 排空节点（drain）：

   ```bash
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
   ```

2. 在节点上停止 DRBD：

   ```bash
   kubectl exec -n cozy-linstor ds/linstor-satellite.<node> -- drbdadm down all
   ```

3. 检查是否已没有任何 zvol 被占用。以下命令必须无任何输出，列出的任何占用者都会阻塞重启：

   ```bash
   kubectl exec -n cozy-linstor ds/linstor-satellite.<node> -- sh -c 'find /sys/block/zd*/holders -mindepth 1 2>/dev/null'
   ```

   若出现 `drbd*` 占用者，说明仍有资源处于启动状态（通常是在该节点上仍处于 Primary 状态的资源）。在同一个 Pod 中使用 `drbdsetup status` 找到该资源，待无任何使用方后重复第 2 步。

   若出现 `dm-*` 占用者，通常是启用了 LINSTOR LUKS 层的资源对应的 dm-crypt 映射，在 DRBD 停止后仍保持打开状态。按名称将其关闭，其中 `dm-N` 替换为上一步检查输出的设备名：

   ```bash
   kubectl exec -n cozy-linstor ds/linstor-satellite.<node> -- sh -c 'cryptsetup close "$(cat /sys/block/dm-N/dm/name)"'
   ```

4. 立即重启节点，或对该节点运行 `talm upgrade`。

5. 待节点恢复并变为 `Ready` 后，恢复其可调度状态：

   ```bash
   kubectl uncordon <node>
   ```

从下一次启动开始，该设置即正式生效，此后重启无需再执行任何手动步骤。在安装时配置中已包含该文档的新集群不受此影响。

#### 通过 values 描述节点网络与镜像仓库（Talm v0.34+）

上文的 `extra*` 键用于扩展预设的精选默认值。另一组键则用于描述此前需要由模板处理的配置部分——过去必须分叉 `templates/_helpers.tpl` 才能实现的拓扑结构，现在可以直接在 `values.yaml` 中表达。两个预设均支持以下全部键值。

| 键 | 类型 | 作用 |
| --- | --- | --- |
| `timeServers` | list | 对应 `machine.time.servers`。此处传入 map 会导致渲染失败——Talos 要求提供 NTP 主机列表。 |
| `extraApiServerArgs`、`extraControllerManagerArgs`、`extraSchedulerArgs` | map | 对应控制平面组件的透传参数。由于 Talos 将该字段类型定义为 `map[string]string`，值会被强制转换为带引号的字符串；嵌套 map、列表或无值的键会被拒绝。与预设内置键冲突时会直接导致渲染失败，而非静默被覆盖。 |
| `registryMirrors` | map | 以镜像仓库主机名为键的镜像源配置，每项包含一个 `endpoints` 列表。缺少协议前缀（scheme）的端点会被拒绝——Talos 会以“unsupported scheme”拒绝此类配置。 |
| `registryTLS` | map | 以镜像源的**端点**主机名（而非上游镜像仓库名）为键的 TLS 配置，从而无需修改镜像源列表即可信任自签名的拉取缓存（pull-through cache）。接受 `ca`（PEM 格式）和/或 `insecureSkipVerify`。若两者均未设置则会被拒绝，以免安全策略处于未声明状态。 |
| `vips` | list | 每个条目定义一个绑定到指定 `link` 的二层（Layer 2）VIP。可在任意节点角色上输出，因此也支持在工作节点上配置存储 VIP。`floatingIP` 仍保留作为单 VIP 简写方式，且可与 `vips` 组合使用。 |
| `network.preserveExisting` | bool | 原样保留节点当前运行的 `machine.network.interfaces` 配置块，而非根据自动发现结果重建按链路划分的文档。适用于 talm 尚无法自动重建的网络拓扑的应急方案。 |
| `network.extraLinks` | list | 声明自动发现尚无法看到的链路——例如链路聚合（bond）、VLAN 和额外地址。详见下文。 |

示例：

```yaml
timeServers:
  - time.cloudflare.com
extraApiServerArgs:
  max-requests-inflight: "2000"
registryMirrors:
  ghcr.io:
    endpoints:
      - https://mirror.example.com
registryTLS:
  mirror.example.com:
    insecureSkipVerify: true
vips:
  - link: bond1
    ip: 192.0.2.254
```

所有键默认均为空，因此未设置这些键的配置渲染结果与之前完全一致。

##### 使用 `network.extraLinks` 声明链路

对于已经具备完整网络拓扑的节点，无需任何额外声明：自动发现机制会自行将每条链路（包括 bond 成员、调优参数、MTU 和 VLAN 子接口）重建为类型化文档。`network.extraLinks` 用于声明节点尚未承载的网络配置。

包含 `addresses` 或 `bond` 的条目用于声明一条新链路；仅包含 `vlans` 的条目则将 VLAN 挂载到已有链路上。条目本身及其下的每个 `vlans` 子项均支持 `mtu` 和 `routes`（路由必须包含 `gateway`；省略 `destination` 表示默认路由）：

```yaml
network:
  extraLinks:
    - interface: bond0
      mtu: 9000
      bond:
        interfaces: [enp3s0, enp4s0]
        mode: 802.3ad
        xmitHashPolicy: layer2+3
        lacpRate: slow
        miimon: 100
      addresses: [192.0.2.10/24]
      routes:
        - gateway: 192.0.2.1
      vlans:
        - vlanId: 100
          addresses: [198.51.100.10/24]
```

列入 `bond.interfaces` 的链路会成为从属接口（slave），不再单独生成自己的文档——这与 bond 存在后自动发现所应用的过滤逻辑一致。因此，将已配置地址的网卡移入 bond 时，必须指明其地址的归属：携带地址的从属接口需要在 bond 条目上声明 `addresses`，携带默认路由的从属接口也需要在 bond 条目上声明 `routes`。遗漏任意一项都会导致渲染中止，并在报错中明确列出需要重新声明的地址和网关，避免将导致节点失联的配置下发下去。

所有会被 Talos 拒绝的非法输入都会在渲染阶段直接报错，并指明出错的文档：包括未指定 `mode` 或使用未知模式的 bond、父接口不存在的 VLAN、超出 1-4094 范围或含小数部分的 `vlanId`、前缀无法解析的地址或路由目标、超出内核 68-65535 范围的 `mtu`，以及与已声明 VIP 冲突的地址——VIP 归属于对应的 `Layer2VIPConfig`，若同时静态绑定该地址会导致主备节点状态不一致。

{{% alert color="info" %}}
`network.extraLinks` 渲染的是仅在 Talos v1.12+ 多文档模式中存在的类型化文档。在更早的模式版本下，渲染会直接中止而不是静默丢弃声明的链路——请提高 `Chart.yaml` 中的 `templateOptions.talosVersion`，或在节点文件主体中自行声明这些链路。
{{% /alert %}}

### 2.3 添加 Keycloak 配置

默认情况下，只能通过令牌认证访问集群。
不过，你可以配置 OIDC 提供方以启用基于账号的身份认证。
此配置从本步骤开始，并在安装 Cozystack 后继续完成。

要将 Keycloak 配置为 OIDC 提供方，请按以下方式修改模板：

-   对于 Talm v0.6.6 及更高版本：在 `./templates/_helpers.tpl` 中将 `keycloak.example.com` 替换为 `keycloak.<your-domain.tld>`。

-   对于早于 v0.6.6 的 Talm 版本，按以下方式更新 `./templates/_helpers.tpl`：

    ```yaml
     cluster:
       apiServer:
         extraArgs:
           oidc-issuer-url: "https://keycloak.example.com/realms/cozy"
           oidc-client-id: "kubernetes"
           oidc-username-claim: "preferred_username"
           oidc-groups-claim: "groups"
    ```


### 2.4 加密用户配置值与密钥脱敏（Talm v0.32+）

除了 `secrets.yaml`（Talos 引导密钥）之外，模板通常还需要向配置中注入运维人员提供的敏感信息，例如镜像仓库密码、OIDC 客户端密钥或静态 Pod 环境变量值。Talm 支持以与 `secrets.yaml` 相同的方式在 git 中加密保存这些敏感值，在渲染时于内存中解密，并防止它们出现在提交的节点文件、终端输出和 CI 日志中。

**第 1 步——将敏感值放入 `values-secret.yaml`：**

```yaml
registryPassword: "s3cr3t-high-entropy-value"
```

**第 2 步——使用项目的 `talm.key` 对其加密**。运行 `talm init --encrypt` 生成 `values-secret.encrypted.yaml`。提交该加密文件，明文文件 `values-secret.yaml` 已被 git 忽略。

**第 3 步——在 `Chart.yaml` 中引用该加密文件**，将其添加到 `templateOptions.valueFiles`，使 `talm template` 和 `talm apply` 都会读取它：

```yaml
templateOptions:
  valueFiles:
    - values-secret.encrypted.yaml
```

切勿仅通过命令行 `--values` 参数传入加密文件：节点文件顶部的 modeline 不会持久化 value 文件列表，导致后续执行 `talm apply` 时重新渲染会丢失该密钥并静默丢弃对应字段。当通过 `--values` 传入加密文件但未将其列入 `templateOptions.valueFiles` 时，Talm 会输出警告。

**第 4 步——在模板中像普通值一样引用**：`{{ .Values.registryPassword | quote }}`。

不同命令对密钥的处理行为如下：

| 命令 | 行为 |
| --- | --- |
| `talm template`（标准输出） | 密钥值渲染为 `***`；传入 `--show-secrets` 可原样打印。 |
| `talm template -I`（节点文件） | 提交的节点文件中完全省略密钥值——仅在 apply 时于内存中重新渲染真实值，因此不会有任何明文（或密文）落盘到 `nodes/*.yaml`。 |
| `talm apply --dry-run` | 两类 diff 均会对密钥脱敏：包括 talm 的结构化漂移预览以及服务端返回的 `Config diff:` 块。传入 `--show-secrets-in-drift` 可显示明文。 |

`--show-secrets-in-drift` 参数控制 apply 演练输出中所有包含敏感信息的内容，涵盖上述用户敏感值以及 Talos 引导凭证（`cluster.ca.key`、`machine.token`、加密密钥、Wireguard 密钥等）。默认情况下，演练模式绝不会以明文打印 CA 私钥或用户密钥。

`talm apply` 支持与 `talm template` 完全一致的全部值来源：`--values`、`--set`、`--set-string`、`--set-file`、`--set-json`、`--set-literal`，并在 `Chart.yaml` 中 `templateOptions.*` 默认值之上进行合并。这确保了 `template` 与 `apply` 的渲染结果完全一致。

**注意事项——基于值的匹配脱敏。** 脱敏机制在整个渲染后的配置中按精确值进行匹配，因此如果某个密钥的明文恰好与普通结构化字符串相同（例如将密码直接设为 `controlplane`，或设为裸端口号 `6443`），无关字段也会一并被脱敏。请务必使用高熵随机值，不要加密容易与普通配置碰撞的低熵字符串。


## 3. 生成节点配置文件

下一步是根据模板生成各节点的配置文件。
创建 `nodes` 目录，并将每个节点采集到的信息生成为对应的节点配置文件：

```bash
mkdir nodes
talm template -e 192.168.123.11 --nodes 192.168.123.11 -t templates/controlplane.yaml -i > nodes/node1.yaml
talm template -e 192.168.123.12 --nodes 192.168.123.12 -t templates/controlplane.yaml -i > nodes/node2.yaml
talm template -e 192.168.123.13 --nodes 192.168.123.13 -t templates/controlplane.yaml -i > nodes/node3.yaml
```

此处必须传入 `--insecure`（`-i`）参数，因为 Talm 需要从尚未初始化、仍处于维护模式的 Talos 节点获取配置数据，而这些节点目前无法接受经过认证的连接。
节点仅会在下一步执行 `talm apply` 时被初始化。

生成的文件中包含一段列出已发现网络接口和磁盘的注释块。
你可以在应用配置前编辑这些文件以自定义网络配置。
例如，若需要配置网络链路聚合（LACP），请参见[配置链路聚合（LACP）](/docs/v1.7/install/how-to/bonding/)。


## 4. 应用配置并引导集群

此时，`node/*.yaml` 中的配置文件已准备就绪，可以应用到各个节点。


### 4.1 应用配置文件

使用 `talm apply` 将配置文件应用到对应的节点：

```bash
talm apply -f nodes/node1.yaml -i
talm apply -f nodes/node2.yaml -i
talm apply -f nodes/node3.yaml -i
```

该命令会初始化节点并建立经过身份验证的连接，此后不再需要传入 `-i`（`--insecure`）。
如果命令执行成功，会返回节点 IP：

```console
$ talm apply -f nodes/node1.yaml -i
- talm: file=nodes/node1.yaml, nodes=[192.168.123.11], endpoints=[192.168.123.11]
```

后续对 `talm apply` 还可以使用以下选项：

- `--dry-run` ——演练模式，显示与现有配置的差异而不做实际修改。
- `-m try` ——试用模式，将在 1 分钟后自动回滚配置。


### 4.2 等待重启

等待所有节点重启完成。
如果使用了 U 盘等安装介质，请将其拔出以确保节点从内部磁盘启动。

节点就绪后会开放端口 `50000`，这表明节点已完成 Talos 配置并完成重启。
如需自动检测节点就绪状态，可参考以下示例：

```bash
timeout 60 sh -c 'until \
  nc -nzv 192.168.123.11 50000 && \
  nc -nzv 192.168.123.12 50000 && \
  nc -nzv 192.168.123.13 50000; \
  do sleep 1; done'
```


### 4.3. 引导 Kubernetes

针对其中一个控制平面节点运行 `talm bootstrap` 以引导 Kubernetes 集群：

```bash
talm bootstrap -f nodes/node1.yaml
```


## 5. 访问 Kubernetes 集群

此时，Kubernetes 集群已准备好安装 Cozystack。

在此步骤之前，你都是通过 Talos API 和 `talosctl` 与集群交互。
后续步骤需要使用 Kubernetes API 和 `kubectl`，因此需要获取 `kubeconfig`。


### 5.1. 获取 kubeconfig

使用 Talm 生成管理员 `kubeconfig`：

```bash
talm kubeconfig -f nodes/node1.yaml
```

该命令会在当前目录生成一个 `kubeconfig` 文件。


### 5.2. 修改集群 API URL

此时 `kubeconfig` 中的集群 API URL 指向私有子网中的浮动 IP（VIP）。

如果你使用公网 IP 而非 floatingIP，请相应更新端点地址。
编辑 `kubeconfig`，将集群 URL 修改为其中一个节点的公网 IP：

```diff
  apiVersion: v1                                                                                                          
  clusters:                                                                                                               
  - cluster:     
      certificate-authority-data: ...                                                                                                         
-     server: https://10.0.1.101:6443   
+     server: https://12.34.56.101:6443   
```


### 5.3. 启用 kubeconfig

最后，设置 `KUBECONFIG` 环境变量或使用其他工具，让 `kubectl` 客户端使用该 kubeconfig：

```bash
export KUBECONFIG=$PWD/kubeconfig
```

{{% alert color="info" %}}
若要使此 `kubeconfig` 永久生效，可以将其设为默认配置（`~/.kube/config`）、使用 `kubectl config use-context`，或采用其他方式。
详情请查看 [Kubernetes 集群访问文档](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/)。
{{% /alert %}}


### 5.4. 检查集群可用性

检查集群是否可用：

```bash
kubectl get ns
```

示例输出：

```console
NAME              STATUS   AGE
default           Active   7m56s
kube-node-lease   Active   7m56s
kube-public       Active   7m56s
kube-system       Active   7m56s
```

### 5.5. 检查节点状态

检查集群节点的状态：

```bash
kubectl get nodes    
```

输出将显示节点状态和 Kubernetes 版本：

```console
NAME    STATUS     ROLES           AGE     VERSION
node1   NotReady   control-plane   7m56s   v1.33.1
node2   NotReady   control-plane   7m56s   v1.33.1
node3   NotReady   control-plane   7m56s   v1.33.1
```

请注意，所有节点均显示为 `STATUS: NotReady`，这在此阶段属于正常现象。
这是因为 Talos 配置中禁用了默认的 [Kubernetes CNI 插件](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/)，以便后续由 Cozystack 安装自己的 CNI 插件。


## 后续步骤

至此，Kubernetes 集群已完成引导，随时可以安装 Cozystack。
要完成部署，请继续按照部署指南操作，从[安装 Cozystack](/docs/v1.7/getting-started/install-cozystack/) 章节开始。
