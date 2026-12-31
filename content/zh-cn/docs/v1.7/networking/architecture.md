---
title: 网络架构
linkTitle: 架构
description: Cozystack 集群网络架构概览：MetalLB 负载均衡、Cilium eBPF 网络以及基于 Kube-OVN 的租户隔离。
weight: 5
aliases:
- /docs/v1.7/reference/applications/architecture
- /docs/reference/applications/architecture
source_digest: sha256:659db47c1ca2dfc4f81d48ab9cd722761e5b1ffdaabb60fbc968fa19161a7a3d
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 采用专为裸金属 Kubernetes 集群设计的多层网络栈。该架构组合了多个组件，各组件分别负责网络的不同层级：

| 层级 | 组件 | 用途 |
| --- | --- | --- |
| 外部负载均衡 | MetalLB | 向外部网络发布服务 |
| 服务负载均衡 | Cilium eBPF | 替代 kube-proxy，内核态 DNAT |
| 网络策略 | Cilium eBPF | Tenant 隔离与安全策略执行 |
| Pod 网络（CNI） | Kube-OVN | 集中式 IPAM、覆盖网络（overlay） |
| 虚拟机 IP 透传 | [cozy-proxy](https://github.com/cozystack/cozy-proxy/) | 将外部 IP 透传到虚拟机内部 |
| 虚拟机辅助网络接口 | [Multus CNI](https://github.com/k8snetworkplumbingwg/multus-cni) | 为虚拟机挂载辅助二层（L2）网络接口 |
| 可观测性 | Hubble（可选） | 网络流量可视化（默认禁用） |

```mermaid
flowchart TD
    EXT["External Clients"]
    RTR["Upstream Router / Gateway"]
    MLB["MetalLB<br/>(L2 ARP / BGP)"]
    CIL["Cilium eBPF<br/>(Service Load Balancing + Network Policies)"]
    OVN["Kube-OVN<br/>(Pod Networking + IPAM)"]
    PODS["Pods"]

    EXT --> RTR
    RTR --> MLB
    MLB --> CIL
    CIL --> OVN
    OVN --> PODS
```

## 集群网络配置

| 参数 | 默认值 |
| --- | --- |
| Pod CIDR | 10.244.0.0/16 |
| Service CIDR | 10.96.0.0/16 |
| Join CIDR | 100.64.0.0/16 |
| 集群域名 | cozy.local |
| 覆盖网络类型 | GENEVE |
| CNI | Kube-OVN |
| kube-proxy 替代方案 | Cilium eBPF |

### 网络栈变体

Cozystack 支持多种网络栈变体，以适配不同类型的集群。可在平台配置中通过 `bundles.system.variant` 选择变体。

| 变体 | 组件 | 目标平台 |
| --- | --- | --- |
| `kubeovn-cilium` | Kube-OVN + Cilium（默认） | Talos Linux |
| `kubeovn-cilium-generic` | Kube-OVN + Cilium | kubeadm、k3s、RKE2 |
| `cilium` | 仅 Cilium | Talos Linux |
| `cilium-generic` | 仅 Cilium | kubeadm、k3s、RKE2 |
| `cilium-kilo` | Cilium + Kilo | Talos Linux |
| `noop` | 无（自备 CNI） | 任意 |

在 Kube-OVN 变体中，Cilium 以链式 CNI（`generic-veth` 模式）运行：Kube-OVN 负责 Pod 网络与 IPAM，而 Cilium 提供服务负载均衡、网络策略执行以及通过 Hubble 实现的可选可观测性。

在仅 Cilium 变体中，Cilium 同时充当 CNI 和服务负载均衡器。

{{% alert color="info" %}}
本文其余部分介绍默认的 `kubeovn-cilium` 变体。
{{% /alert %}}

### FQDN 与七层（L7）策略限制

{{% alert color="warning" %}}
在默认的 Kube-OVN + Cilium 网络栈上，请勿依赖 `toFQDNs` 规则实施基于 FQDN 的出站流量控制。Cilium 的 `generic-veth` 链式模式存在[上游七层策略限制](https://docs.cilium.io/en/stable/installation/cni-chaining-generic-veth/)。
FQDN 规则依赖 DNS 流量经过 Cilium 的 DNS 代理；在此配置下，添加 `rules.dns` 启用该代理还可能破坏 Pod 的 DNS 解析。API 接受了某个 `CiliumNetworkPolicy` 并不意味着其规则会在数据平面生效。
{{% /alert %}}

对于管理集群中的工作负载，请根据目标特点使用带有端点（endpoint）、实体（entity）或 CIDR 选择器的三层/四层（L3/L4）规则。这些规则限制地址和端口，但不提供域名过滤功能。
有关此已知限制的报告，请参阅 [cozystack/cozystack#3820](https://github.com/cozystack/cozystack/issues/3820)。

#### 在保留虚拟机网络的同时使用 FQDN 策略

当工作负载需要 FQDN 或其他七层（L7）策略，同时平台仍需保留基于 Kube-OVN 的虚拟机网络时，一种方案是将这些工作负载运行在以 Cilium 为主 CNI 的[托管 Kubernetes 集群](/docs/v1.7/kubernetes/)中。管理集群保持 Kube-OVN + Cilium；而在 Cilium 未链式挂载到 Kube-OVN 的托管集群内部应用工作负载策略。

这种方式无需更改管理集群的 CNI 即可隔离两种网络需求。代价是需要额外运维一个集群，且该集群中的策略仅作用于其自身的工作负载，不适用于管理集群中的 Pod 或虚拟机。FQDN 规则允许访问从匹配的 DNS 响应中学到的目标 IP；它无法区分共享同一 IP 地址的不同域名，不检查加密的应用内容，也不能替代 WAF。

在依赖这些策略之前，请在已部署的集群中测试 Pod DNS、允许访问的目标、禁止访问的目标以及任何必需的内部 Service 或 LoadBalancer 路径。检查所有选中该工作负载的策略：另一条出站放行规则可能会将访问范围扩大至 FQDN 允许列表之外。

### Pod CIDR 分配（Kube-OVN）

Kube-OVN 采用**共享 Pod CIDR** 模型：

- 所有 Pod 从同一个共享 IP 池（10.244.0.0/16）获取地址
- IP 地址通过 Kube-OVN 的 IPAM 集中分配
- 不按节点拆分 CIDR（不同于 Calico 或 Flannel）
- 由于 IP 不绑定到特定节点的 CIDR 块，Pod 重新调度到其他节点时仍可保留原地址
- 节点间 Pod 通信使用 GENEVE 隧道（Join CIDR：100.64.0.0/16）

## 通过 MetalLB 引入外部流量

MetalLB 是面向裸金属 Kubernetes 集群的负载均衡器实现。它为 `LoadBalancer` 类型的 Service 分配外部 IP 地址，使外部流量能够到达集群。

```mermaid
flowchart TD
    CLIENT["External Client"]
    RTR["Upstream Router"]

    subgraph CLUSTER["Kubernetes Cluster"]
        S1["Node 1<br/>MetalLB Speaker"]
        S2["Node 2<br/>MetalLB Speaker"]
        S3["Node 3<br/>MetalLB Speaker"]
        CIL["Cilium (eBPF)<br/>Service Load Balancing<br/>DNAT to Pod IP"]
        POD["Target Pod<br/>(Pod CIDR)"]
    end

    CLIENT -->|"Traffic to external IP<br/>(e.g. 10.x.x.20)"| RTR
    RTR -->|"L2 (ARP) or BGP"| S1
    RTR -->|"L2 (ARP) or BGP"| S2
    RTR -->|"L2 (ARP) or BGP"| S3
    S1 --> CIL
    S2 --> CIL
    S3 --> CIL
    CIL --> POD
```

### 二层模式（ARP）

在二层（L2）模式下，MetalLB 响应针对 Service 外部 IP 的 ARP 请求。单个节点成为该 IP 的“主节点（leader）”并接收所有流量。

工作原理如下：

1. 某个节点上的 MetalLB speaker 认领外部 IP
2. 该 speaker 响应 ARP 请求：“IP X 位于 MAC aa:bb:cc:dd:ee:ff”
3. 发往该 IP 的所有流量均送往主节点
4. 节点上的 Cilium 执行 DNAT，将流量转发至实际 Pod

```mermaid
sequenceDiagram
    participant C as Client
    participant L as Node (MetalLB Leader)
    participant CIL as Cilium (eBPF)
    participant P as Pod

    C->>L: ARP: Who has 10.x.x.20?
    L-->>C: ARP Reply: 10.x.x.20 is at aa:bb:cc:dd:ee:ff
    C->>L: Send traffic to 10.x.x.20
    L->>CIL: Packet enters kernel
    CIL->>P: DNAT → Pod 10.244.x.x:8080
```

{{% alert color="info" %}}
在 L2 模式下，对于给定的 Service IP，同一时间仅由一个节点处理流量。主节点宕机时会发生故障转移，但单个 Service 不会在多个节点之间实现真正的负载均衡。
{{% /alert %}}

### BGP 模式

在 BGP 模式下，MetalLB 与上游路由器建立 BGP 会话，并为 Service IP 通告 /32 路由，从而实现跨节点的真正 ECMP 负载均衡。

工作原理如下：

1. MetalLB speaker 与上游路由器建立 BGP 会话
2. 每个 speaker 将 Service IP 作为 /32 路由进行通告
3. 路由器为同一前缀学习到多个下一跳
4. ECMP 将流量分发至各个节点
5. 接收节点上的 Cilium 执行 DNAT，将流量转发至实际 Pod

```mermaid
sequenceDiagram
    participant S1 as Node 1 (Speaker)
    participant S2 as Node 2 (Speaker)
    participant S3 as Node 3 (Speaker)
    participant R as Upstream Router
    participant CIL as Cilium (eBPF)
    participant P as Pod

    S1->>R: BGP UPDATE: 10.x.x.20/32 via Node 1
    S2->>R: BGP UPDATE: 10.x.x.20/32 via Node 2
    S3->>R: BGP UPDATE: 10.x.x.20/32 via Node 3
    Note over R: ECMP: 3 next-hops for 10.x.x.20/32
    R->>S1: Traffic (1/3)
    R->>S2: Traffic (1/3)
    R->>S3: Traffic (1/3)
    S1->>CIL: Packet enters kernel
    CIL->>P: DNAT → Pod
```

### 外部流量的 VLAN 集成

外部流量可以通过额外的 VLAN（客户端 VLAN、DMZ、公网等）接入集群，随后经由 MetalLB 和 Cilium 路由到各个服务。

```mermaid
flowchart TD
    EXT["External Traffic"]

    subgraph VLANs["Additional VLANs<br/>(Client, DMZ, Public, etc.)"]
        V1["VLAN A"]
        V2["VLAN B"]
    end

    subgraph LB["MetalLB"]
        L2["L2 Mode → Service → Pod"]
        BGP["BGP Mode → Service → Pod"]
    end

    EXT --> VLANs
    V1 --> L2
    V2 --> BGP
```

## Cilium 替代 kube-proxy

Cilium 通过将 eBPF 程序直接挂载到 Linux 内核中来替代 kube-proxy，从而提供更高效的数据包处理和更丰富的能力。

### 传统 kube-proxy（iptables）与 Cilium eBPF 对比

```mermaid
flowchart LR
    subgraph IPTABLES["kube-proxy (iptables)"]
        direction LR
        P1["Packet"] --> IPT["iptables<br/>PREROUTING"]
        IPT --> NAT["NAT chains<br/>O(n) rule traversal"]
        NAT --> DNAT1["DNAT to Pod"]
        DNAT1 --> POD1["Pod"]
    end

    subgraph EBPF["Cilium (eBPF)"]
        direction LR
        P2["Packet"] --> BPF["eBPF program<br/>(TC/XDP)"]
        BPF --> MAP["eBPF map lookup<br/>O(1) hash"]
        MAP --> DNAT2["DNAT"]
        DNAT2 --> POD2["Pod"]
    end
```

关键差异：

| 维度 | kube-proxy（iptables） | Cilium（eBPF） |
| --- | --- | --- |
| 查找复杂度 | O(n) 规则线性遍历 | O(1) 哈希查找 |
| 执行上下文 | 存在用户态开销 | 原生内核态执行 |
| 上下文切换 | 需要 | 无需 |
| 可扩展性 | 随服务数量增长而下降 | 保持恒定性能 |

### eBPF 架构

```mermaid
flowchart TD
    subgraph KERNEL["Kernel Space"]
        subgraph BPF["eBPF Programs"]
            TC["TC<br/>(ingress/egress)"]
            XDP["XDP<br/>(fastest path)"]
            SOCK["Socket-level<br/>(connect, sendmsg)"]
        end

        subgraph MAPS["eBPF Maps"]
            SVC["Service Tables"]
            EP["Endpoint Maps"]
            POL["Policy Maps"]
        end

        TC --> MAPS
        XDP --> MAPS
        SOCK --> MAPS
    end
```

## 基于 Kube-OVN 和 Cilium 的 Tenant 隔离

在多租户 Cozystack 集群中，所有租户共享同一个 Pod CIDR。这种设计依然安全，因为隔离是由 Cilium eBPF 策略在内核层强制实施的，而非依赖网络分段。即便共享同一 IP 池，租户之间也无法互相通信。Kube-OVN 从该共享池集中分配 IP，而不按节点拆分 CIDR。

### CNI 架构

```mermaid
flowchart TD
    subgraph KO["Kube-OVN"]
        IPAM["Centralized IPAM — Shared pool 10.244.0.0/16"]
        OVN["OVN/OVS Overlay Network (GENEVE)"]
        SUBNET["Subnet management per namespace/tenant"]
    end

    subgraph CIL["Cilium"]
        POLICY["eBPF Network Policies"]
        SVCBAL["Service Load Balancing (kube-proxy replacement)"]
        IDENT["Identity-based Security"]
        HUB["Observability via Hubble"]
    end

    KO --> CIL
```

Kube-OVN 作为主 CNI 插件提供 Pod 网络和 IPAM。Kube-OVN 自身的网络策略引擎处于禁用状态（`ENABLE_NP: false`），所有策略执行均委托给 Cilium。Cilium 作为链式 CNI 组件（`generic-veth` 模式）运行，通过 eBPF 强制执行网络策略并替代 kube-proxy 执行服务负载均衡。

### Tenant 隔离模型

```mermaid
flowchart TD
    TA["Tenant A — Namespace app-a<br/>Pods: 10.244.0.10, 10.244.0.11"]
    TB["Tenant B — Namespace app-b<br/>Pods: 10.244.1.20, 10.244.1.21"]
    TC["Tenant C — Namespace app-c<br/>Pods: 10.244.2.30, 10.244.2.31"]

    ENGINE{"Cilium eBPF Policy Engine"}

    TA --> ENGINE
    TB --> ENGINE
    TC --> ENGINE

    ENGINE -->|"A ↔ A — ALLOWED"| ALLOW["Same-tenant traffic passes"]
    ENGINE -->|"A ↔ B — DENIED"| DENY["Cross-tenant traffic dropped"]
```

### 基于身份的安全机制

Cilium 会根据每个端点（Pod）的标签为其分配一个**安全身份（security identity）**。网络策略基于这些身份而非 IP 地址来执行。

```mermaid
flowchart LR
    POD["Pod: frontend-abc123<br/>Labels: app=frontend,<br/>tenant=acme, env=prod"]
    AGENT["Cilium Agent<br/>Hash(labels) → Identity: 12345"]
    BPFMAP["eBPF Map<br/>10.244.0.10 → Identity 12345"]

    POD --> AGENT
    AGENT --> BPFMAP
```

### 内核态策略执行

当数据包在 Pod 之间传输时，Cilium 完全在内核空间执行策略检查：

```mermaid
flowchart TD
    PKT["Packet: 10.244.0.10 → 10.244.1.20"]
    STEP1["1. Lookup source identity:<br/>10.244.0.10 → ID 12345 (tenant-a)"]
    STEP2["2. Lookup destination identity:<br/>10.244.1.20 → ID 67890 (tenant-b)"]
    STEP3["3. Check policy map:<br/>(12345, 67890, TCP, 80) → DENY"]
    DROP["4. DROP packet"]

    PKT --> STEP1 --> STEP2 --> STEP3 --> DROP
```

整个过程全部在内核空间完成，耗时约 100 纳秒。

### 为何 eBPF 策略执行安全可靠

| 特性 | 说明 |
| --- | --- |
| **验证器（Verifier）** | eBPF 程序在加载前经过严格验证——不会引发崩溃或死循环 |
| **隔离性** | 程序运行在受限的内核上下文中 |
| **无法绕过用户态** | 所有网络流量都必须经过 eBPF 钩子 |
| **原子更新** | 策略变更具备原子性——不存在竞态条件 |
| **内核态执行** | 无需上下文切换，性能高于用户态 |

### 内核级强制执行

```mermaid
flowchart TD
    subgraph US["User Space"]
        PODA["Pod A<br/>(Tenant A)"]
        PODB["Pod B<br/>(Tenant B)"]
        NOTE["Cannot bypass policy —<br/>traffic MUST go through kernel"]
    end

    subgraph KS["Kernel Space"]
        EBPF["eBPF Programs<br/>• Attached to network interfaces<br/>• Run in privileged kernel context<br/>• Verified by kernel<br/>• Cannot be bypassed by userspace<br/>• Atomic policy updates"]
    end

    US -->|"all traffic"| KS
```

### 默认拒绝与命名空间隔离

{{% alert color="warning" %}}
默认情况下，Kubernetes 允许所有 Pod 之间互相通信。Cozystack 在创建租户时会自动应用 CiliumNetworkPolicy 和 CiliumClusterwideNetworkPolicy 资源。这些策略强制实施命名空间级隔离，并限制对系统端口（etcd、kubelet、控制器）的访问。
{{% /alert %}}

Cozystack 使用分层租户标签实现隔离。策略匹配 `tenant.cozystack.io/*` 命名空间标签，使父租户能够包含子租户命名空间。示例：

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: allow-internal-communication
  namespace: tenant-example
spec:
  endpointSelector: {}
  ingress:
    - fromEndpoints:
        - matchLabels:
            k8s:io.cilium.k8s.namespace.labels.tenant.cozystack.io/tenant-example: ""
  egress:
    - toEndpoints:
        - matchLabels:
            k8s:io.cilium.k8s.namespace.labels.tenant.cozystack.io/tenant-example: ""
    - toEntities:
        - kube-apiserver
        - cluster
```

### 主机防火墙与节点 IPv6

Cozystack 启用了 Cilium 主机防火墙（`hostFirewall.enabled: true`），用于在节点层面强制执行上述系统端口限制。由于 Pod 网络由 Kube-OVN 提供，Cilium 的 IPv6 数据路径保持禁用（`ipv6.enabled: false`）。

在上游 Cilium 中，这种组合会在策略评估之前丢弃节点网络设备上的所有 IPv6 流量。这会破坏 IPv6 邻居发现（Neighbor Discovery），进而中断所有节点级 IPv6 连通性——例如三层（L3）架构上基于链路本地地址的 BGP unnumbered 对等连接。由于丢弃发生在策略执行之前，即便配置 `CiliumClusterwideNetworkPolicy` 也无法放行这类流量。

Cozystack 附带的 Cilium 镜像包含一个 BPF 补丁，会将 IPv6 流量交由内核协议栈处理，与禁用主机防火墙时的行为一致。该补丁会一直保留，直至上游提供等效修复。实现详情请参阅 [cozystack/cozystack#2871](https://github.com/cozystack/cozystack/pull/2871)。实际影响如下：

- 在启用主机防火墙的情况下，节点 IPv6（邻居发现、基于链路本地地址的 BGP 以及其他所有节点级 IPv6 流量）仍能正常工作。
- Cilium 主机策略仅作用于 IPv4。Cilium 不会过滤节点 IPv6；如果通过 IPv6 暴露的节点需要流量过滤，必须通过其他手段实现。

如需完全关闭主机防火墙，请在 `cozystack.networking` Package 的 values 中设置 `cilium.hostFirewall.enabled: false`。请注意，这也会禁用所有 IPv4 主机策略，包括系统端口限制。

## 使用 Hubble 实现可观测性

Hubble 为 Cilium 数据平面提供网络流量可视化能力。它已包含在 Cozystack 网络栈中，但**默认禁用**以降低资源消耗。

启用后，Hubble 提供以下能力：

- 所有 Pod 间流量与外部流量的实时流日志
- DNS 查询可视化
- HTTP/gRPC 请求级指标
- Prometheus 指标集成
- 用于流量可视化的 Web UI

要启用 Hubble，请在 Cilium 配置中设置以下参数：

```yaml
cilium:
  hubble:
    enabled: true
    relay:
      enabled: true
    ui:
      enabled: true
```

请参阅[启用 Hubble 实现网络可观测性](/docs/v1.7/networking/hubble/)，了解所需的指标列表、Cozystack 预置的 Grafana 仪表板以及故障排查方法。其余配置项请参阅上游 [Cilium Hubble 文档](https://docs.cilium.io/en/stable/observability/hubble/)。

## 流量路径汇总

### 外部访问

```mermaid
flowchart LR
    C["Client"] --> R["Router"]
    R --> M["MetalLB<br/>(L2/BGP)"]
    M --> N["Node"]
    N --> E["Cilium eBPF"]
    E --> P["Pod"]
```

### Tenant 隔离

```mermaid
flowchart LR
    A["Pod A"] --> CHECK{"eBPF<br/>Policy Check"}
    CHECK -->|"Cross-tenant"| DENY["DENY"]
    CHECK -->|"Same tenant"| ALLOW["ALLOW → Pod A'"]
```
