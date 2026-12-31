---
title: 为 LINSTOR 配置专用网络
linkTitle: 专用网络
description: 将 LINSTOR 复制流量定向到专用网络接口，以获得更高的可靠性与性能。
weight: 10
aliases:
- /docs/v1.7/operations/storage/dedicated-network
source_digest: sha256:852e8e02492751faf6d769d17f3ea388c6a211e7f721f3ccab76b66ec5927221
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何将 LINSTOR 复制流量重定向到专用网络接口，从而提升存储的可靠性与性能。

## 简介

Cozystack 平台旨在支持高可用（HA）工作负载，
这意味着即使一个或多个节点离线，系统仍必须持续运行。
Kubernetes 对无状态工作负载已经能够很好地处理高可用；
然而，文件存储或虚拟机磁盘等有状态工作负载还需要可靠的存储后端。

当你为 PersistentVolumeClaim（PVC）或 DataVolume 选择 `replicated` 存储类时，
LINSTOR 会在不同节点之间创建多个同步数据副本。
这样一来，即便某个节点发生故障（如断电、硬件损坏等），
数据依然可以在其他节点上立即可用。

这种可靠性是有代价的：根据工作负载强度的不同，
存储复制可能会产生大量的网络流量。

如果节点配备了多个网络接口，可以将其中一个专用于存储流量以提升性能。
这样做可将复制流量与其他工作负载隔离开来，避免潜在的网络瓶颈。

## 什么时候需要专用存储网络？

并非一开始就必须为存储流量搭建专用网络。
在小规模集群或概念验证（PoC）集群中，默认网络配置通常已经足够。
过早优化往往会带来不必要的复杂性。

不过，在规模较大的集群中，存储复制流量经常会成为性能瓶颈，
可能会占满可用带宽并干扰共享同一网络的其他工作负载。

如果节点只有一个网络接口，且你不确定是否需要专用接口，
建议先在真实工作负载下观察实际的存储流量。
一种实用做法是在现有接口上为存储复制流量划分一个 VLAN，
这样无需新增硬件即可监控带宽占用。

如果流量持续居高不下或影响了应用性能，
那么迁移到专用网络就是一项值得实施的优化。


## 术语与定义

在继续之前，先明确基于 LINSTOR 的环境中各类网络接口的相关术语：

-   **Kubernetes 节点默认路由**<br/>
    节点用于出站流量的默认路由。
    可通过 `ip route show default` 查看。

-   **Kubernetes 节点默认源 IP**<br/>
    与默认路由关联的 IP 地址。
    它通常是所有出站流量的源 IP，可通过同一命令验证。

-   **Kubernetes 节点内部 IP**<br/>
    Kubernetes 用于内部通信的地址。
    它通常与默认源 IP 相同，但并不总是如此。
    可通过 `kubectl get nodes -o wide` 检查。

-   **LINSTOR Satellite 默认接口**<br/>
    这里的配置行为相对不那么直观。
    Piraeus Operator 启动 LINSTOR Satellite 时，会设置一个或两个默认接口：`default-ipv4` 和 `default-ipv6`。
    通常只有 IPv4 可用。
    默认接口在启动时取自节点的默认源 IP，并在 Satellite 重启前保持不变。
    你可以在 Satellite 运行期间修改该接口，但 Piraeus Operator 会在下次重启时将其重置。

-   **LINSTOR Satellite 附加接口**<br/>
    你可以手动为 LINSTOR Satellite 添加更多接口。
    这些接口保存在 LINSTOR Controller 数据库中，重启后依然保留，
    Piraeus Operator 不会修改或删除它们。
    截至本文撰写时，Piraeus Operator 尚不支持通过 Kubernetes 自定义资源声明附加接口。

-   **LINSTOR 活动 Satellite 连接**<br/>
    LINSTOR Controller 与每个 Satellite 通信时，只会使用唯一一个接口。
    默认情况下是 `default-ipv4` 接口。
    虽然可以使用 LINSTOR CLI 更改它，但 Piraeus Operator 会在下次 Satellite 重启时将其还原。

-   **LINSTOR 节点连接（路径）**<br/>
    定义 LINSTOR Satellite 之间如何进行同步复制通信。
    这正是本指南将要配置的设置。
    节点连接既可以通过 Piraeus CRD 定义，也可以通过 CLI 命令定义。
    Piraeus Operator 不会覆盖或重置手动定义的连接，
    但最近应用的配置具有最高优先级。


## 理解默认 IP 分配

以下是 LINSTOR 的典型 `node list` 输出：

```
LINSTOR ==> node list
╭───────────────────────────────────────────────────────╮
┊ Node   ┊ NodeType  ┊ Addresses               ┊ State  ┊
╞═══════════════════════════════════════════════════════╡
┊ node01 ┊ SATELLITE ┊ 10.78.22.146:3367 (SSL) ┊ Online ┊
┊ node02 ┊ SATELLITE ┊ 10.78.22.37:3367 (SSL)  ┊ Online ┊
┊ node03 ┊ SATELLITE ┊ 10.78.22.53:3367 (SSL)  ┊ Online ┊
┊ node04 ┊ SATELLITE ┊ 10.78.22.230:3367 (SSL) ┊ Online ┊
┊ node05 ┊ SATELLITE ┊ 10.78.22.150:3367 (SSL) ┊ Online ┊
╰───────────────────────────────────────────────────────╯
```

这些 IP 地址通常与 Kubernetes 节点内部 IP 及默认路由 IP 一致。
默认情况下，存储复制流量使用的就是这些地址。

你可能会想到直接修改这些地址来将存储流量重定向到其他接口，
但这样做是行不通的。

每次重启时，Piraeus Operator 都会获取 Satellite Pod 当前的 IP 地址，
并使用该 IP（通常是 Kubernetes 节点内部地址）来配置默认 LINSTOR 接口。

即便尝试更改 Kubernetes 内部 IP，存储复制流量也不会自动迁移到其他接口；
此外，这种更改会影响节点上的**所有**流量，而不仅仅是 LINSTOR 复制流量。

要正确地将存储流量与其他工作负载隔离，请使用下一节介绍的**节点连接**。

## Satellite 接口

默认情况下，LINSTOR 仅为每个 Satellite 配置一个接口：`default-ipv4`，
源自 Kubernetes 节点的默认 IP。
以下是 LINSTOR Satellite 默认接口列表的示例：

```
LINSTOR ==> node interface list node01
╭─────────────────────────────────────────────────────────────────╮
┊ node01    ┊ NetInterface ┊ IP           ┊ Port ┊ EncryptionType ┊
╞═════════════════════════════════════════════════════════════════╡
┊ + StltCon ┊ default-ipv4 ┊ 10.78.22.146 ┊ 3367 ┊ SSL            ┊
╰─────────────────────────────────────────────────────────────────╯
```

该 IP 在 Satellite 启动时取自 Kubernetes 节点。
如果节点上存在其他接口，它们不会被自动添加。

要通过另一网络传输存储流量，可以手动添加第二个接口：

```
LINSTOR ==> node interface create node01 optic-san 10.78.24.201
SUCCESS:
Description:
    New netInterface 'optic-san' on node 'node01' registered.
Details:
    NetInterface 'optic-san' on node 'node01' UUID is: aa28f583-ca91-4cac-b749-67fe54e72c10

LINSTOR ==> node interface list node01
╭─────────────────────────────────────────────────────────────────╮
┊ node01    ┊ NetInterface ┊ IP           ┊ Port ┊ EncryptionType ┊
╞═════════════════════════════════════════════════════════════════╡
┊ + StltCon ┊ default-ipv4 ┊ 10.78.22.146 ┊ 3367 ┊ SSL            ┊
┊ +         ┊ optic-san    ┊ 10.78.24.201 ┊      ┊                ┊
╰─────────────────────────────────────────────────────────────────╯
```

你无需了解底层 Linux 网络接口的名称，
可以随意命名——LINSTOR 不会校验该 IP 是否确实已分配给对应节点。

只有 `default-ipv4` 接口带有 `StltCon` 标记，
表示它是 LINSTOR Controller 用于与 Satellite 通信的接口。

虽然可以通过 LINSTOR CLI 手动更改活动 Satellite 连接，
但 Piraeus Operator 会在下次重启时将其重置。
手动修改活动连接仅适用于非 Kubernetes 部署环境。

要让存储复制使用新接口，还需要定义节点连接。
但在此之前，请先为其余节点重复上述接口创建操作：

```
LINSTOR ==> node interface create node02 optic-san 10.78.24.202
LINSTOR ==> node interface create node03 optic-san 10.78.24.203
LINSTOR ==> node interface create node04 optic-san 10.78.24.204
LINSTOR ==> node interface create node05 optic-san 10.78.24.205
```

## 节点连接

LINSTOR 节点连接定义了 Satellite 之间如何通信以实现数据的同步复制。
每对 Satellite 之间都应定义一条连接路径。

与 Satellite 接口不同，节点连接既可以通过 CLI 手动定义，
也可以通过 Kubernetes 自定义资源以声明式方式定义。
在小型集群中，手动创建连接通常尚可管理；
但随着集群规模扩大，采用统一的命名规范并在单个资源定义中描述所有连接路径会高效得多。

以下各节将分别介绍这两种方法。


### 手动方式

你可以使用 LINSTOR CLI 手动创建节点连接。
查看命令语法如下：

```
LINSTOR ==> node-connection path create -h
usage: linstor node-connection path create [-h]
                                           node_a node_b path_name
                                           netinterface_a netinterface_b
Creates a new node connection path.

positional arguments:
  node_a          1. Node of the connection
  node_b          2. Node of the connection
  path_name       Name of the created path
  netinterface_a  Netinterface name to use for 1. node
  netinterface_b  Netinterface name to use for the 2. node
```

示例：在 `node01` 和 `node02` 之间创建连接，两侧均使用 `optic-san` 接口：

```
LINSTOR ==> node-connection path create node01 node02 node01-02 optic-san optic-san
SUCCESS:
    Successfully set property key(s): Paths/node01-02/node01,Paths/node01-02/node02
SUCCESS:
Description:
    Node connection between nodes 'node01' and 'node02' modified.
Details:
    Node connection between nodes 'node01' and 'node02' UUID is: c1f4ee6a-776e-46ba-9e74-99afce38d90f
SUCCESS:
    (node02) Node changes applied.
SUCCESS:
    (node02) Resource '`pvc-6f535d3a-82c1-46ab-80fe-5a59ee8bff44`' [DRBD] adjusted.
....
```

连接创建完成后，LINSTOR 会立即更新所有受影响的 DRBD 资源，使其切换至新路径。

每对节点只需创建一条路径，
无需额外定义反向路径。

你可以验证配置结果：

```
LINSTOR ==> node-connection path list node01 node02
╭────────────────────────────────────╮
┊ Key                    ┊ Value     ┊
╞════════════════════════════════════╡
┊ Paths/node01-02/node01 ┊ optic-san ┊
┊ Paths/node01-02/node02 ┊ optic-san ┊
╰────────────────────────────────────╯

LINSTOR ==> node-connection path list node02 node01
╭────────────────────────────────────╮
┊ Key                    ┊ Value     ┊
╞════════════════════════════════════╡
┊ Paths/node01-02/node01 ┊ optic-san ┊
┊ Paths/node01-02/node02 ┊ optic-san ┊
╰────────────────────────────────────╯

LINSTOR ==> node-connection list node01 node02
╭─────────────────────────────────────────────────────╮
┊ Node A ┊ Node B ┊ Properties                        ┊
╞═════════════════════════════════════════════════════╡
┊ node01 ┊ node02 ┊ node01=optic-san,node02=optic-... ┊
╰─────────────────────────────────────────────────────╯

LINSTOR ==> node-connection list node02 node01
╭─────────────────────────────────────────────────────╮
┊ Node A ┊ Node B ┊ Properties                        ┊
╞═════════════════════════════════════════════════════╡
┊ node01 ┊ node02 ┊ node01=optic-san,node02=optic-... ┊
╰─────────────────────────────────────────────────────╯
```

### CRD 方式

下面介绍使用 Kubernetes CRD（自定义资源定义）的方法。

{{% alert color="warning" %}}
截至本文撰写时，Piraeus Operator 在处理缺失接口方面存在已知问题：
调谐（reconciliation）重试之间没有退避延迟。
即便只缺失一个接口，控制器也可能占满其 100% 的 CPU 限额。

应用 CRD 之前，请务必确认所有必需的接口均已存在。
变更后请监控控制器 Pod，确保其未发生过载。
{{% /alert %}}

随着节点数量增加，所需的节点连接数量会迅速增长：
3 个节点需要 3 条连接，
5 个节点需要 10 条连接，
10 个节点需要 45 条连接，以此类推。

不必逐一手动创建连接，你可以使用单个 `LinstorNodeConnection` 自定义资源一次性定义所有路径。

使用此方法需满足以下条件：

-   所有涉及的节点必须使用相同的接口名称。
-   在应用 CRD 之前，必须已在所有节点上创建好该接口。

以下是 LinstorNodeConnection 自定义资源（CR）示例：

```yaml
apiVersion: piraeus.io/v1
kind: LinstorNodeConnection
metadata:
  name: dedicated
spec:
  paths:
    - name: dedicated
      interface: optic-san
```

使用以下命令应用该 CRD：

```bash
kubectl apply -f linstor-node-connections.yaml
```

应用后，可以验证已创建的连接：

```
LINSTOR ==> node-connection list
╭─────────────────────────────────────────────────────╮
┊ Node A ┊ Node B ┊ Properties                        ┊
╞═════════════════════════════════════════════════════╡
┊ node01 ┊ node02 ┊ last-applied=["Paths/dedicated... ┊
┊ node01 ┊ node03 ┊ last-applied=["Paths/dedicated... ┊
┊ node01 ┊ node04 ┊ last-applied=["Paths/dedicated... ┊
┊ node01 ┊ node05 ┊ last-applied=["Paths/dedicated... ┊
┊ node02 ┊ node03 ┊ last-applied=["Paths/dedicated... ┊
┊ node02 ┊ node04 ┊ last-applied=["Paths/dedicated... ┊
┊ node02 ┊ node05 ┊ last-applied=["Paths/dedicated... ┊
┊ node03 ┊ node04 ┊ last-applied=["Paths/dedicated... ┊
┊ node03 ┊ node05 ┊ last-applied=["Paths/dedicated... ┊
┊ node04 ┊ node05 ┊ last-applied=["Paths/dedicated... ┊
╰─────────────────────────────────────────────────────╯
```

此时你可能仍会看到之前手动创建的旧路径。
最近应用的连接具有优先权。

在此示例中，可以看到 `node01` 和 `node02` 的旧路径仍在列表中：

```
LINSTOR ==> node-connection path list node01 node02
╭────────────────────────────────────╮
┊ Key                    ┊ Value     ┊
╞════════════════════════════════════╡
┊ Paths/dedicated/node01 ┊ optic-san ┊
┊ Paths/dedicated/node02 ┊ optic-san ┊
┊ Paths/node01-02/node01 ┊ optic-san ┊
┊ Paths/node01-02/node02 ┊ optic-san ┊
╰────────────────────────────────────╯

LINSTOR ==> node-connection path list node01 node03
╭────────────────────────────────────╮
┊ Key                    ┊ Value     ┊
╞════════════════════════════════════╡
┊ Paths/dedicated/node01 ┊ optic-san ┊
┊ Paths/dedicated/node03 ┊ optic-san ┊
╰────────────────────────────────────╯
```

为了保持配置整洁，可以删除旧的手动路径：

```
LINSTOR ==> linstor node-connection path delete node01 node02 node01-02
SUCCESS:
    Successfully deleted property key(s): Paths/node01-02/node02,Paths/node01-02/node01
....
```

删除后的状态：

```console
LINSTOR ==> node-connection path list node01 node02
╭────────────────────────────────────╮
┊ Key                    ┊ Value     ┊
╞════════════════════════════════════╡
┊ Paths/dedicated/node01 ┊ optic-san ┊
┊ Paths/dedicated/node02 ┊ optic-san ┊
╰────────────────────────────────────╯
```

### 高级 CRD 方式

请参阅
[多数据中心专用存储网络指南](/docs/v1.7/operations/stretched/linstor-dedicated-network/) 中的示例。
