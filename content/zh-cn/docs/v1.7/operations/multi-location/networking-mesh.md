---
title: 网络网格
linkTitle: 网络网格
description: 配置 Kilo WireGuard 网格与 Cilium，实现多地域集群互联。
weight: 10
source_digest: sha256:aca69ff0e763f550aa5776f15b8efb83c74ac25121156d3d8a68b3f38c110d70
l10n: mt
translation_review: auto-reviewed
---

Kilo 在集群的多个物理位置之间构建 WireGuard 网格。与 Cilium 协同运行时，它通过 Cilium 的 VxLAN 覆盖网络路由 IPIP 封装流量，从而即使云网络拦截原始 IPIP（协议号 4）数据包，跨地域流量仍能正常互通。

## 选择 cilium-kilo 网络变体

在平台初始化期间，选择 **cilium-kilo** 网络变体。该变体将 Cilium 和 Kilo 作为集成技术栈一并部署，并自动完成所需配置：

## 工作原理

1. Kilo 以 `--local=false` 模式运行——它不管理同一位置内部的路由（由 Cilium 负责）
2. Kilo 在各位置的 Leader 节点之间建立 WireGuard 隧道（`kilo0`）
3. 每个位置的非 Leader 节点通过 IPIP 封装将流量发往本位置 Leader，并经由 Cilium 的 VxLAN 覆盖网络路由，从而访问远程位置
4. Leader 解封装 IPIP 流量，并通过 WireGuard 隧道转发
5. Cilium 的 `enable-ipip-termination` 选项会创建 `cilium_tunl` 接口（内核 `tunl0` 重命名而来）供 Kilo 用于 IPIP 收发——若未启用该选项，内核会在隧道设备上检测到发送递归（TX recursion）

## 云端节点的 Talos 机器配置

云端工作节点必须在其 Talos 机器配置中包含 Kilo 注解：

```yaml
machine:
  nodeAnnotations:
    kilo.squat.ai/location: <cloud-location-name>
    kilo.squat.ai/persistent-keepalive: "20"
  nodeLabels:
    topology.kubernetes.io/zone: <cloud-location-name>
```

{{% alert title="注意" color="info" %}}
Kilo 从**节点注解**（而非标签）中读取 `kilo.squat.ai/location`。对于位于 NAT 之后的云端节点，`persistent-keepalive` 注解至关重要——它启用 WireGuard NAT 穿透，使 Kilo 能够自动发现真实的公网端点。
{{% /alert %}}

## 允许的位置 IP（Allowed location IPs）

默认情况下，Kilo 仅通过 WireGuard 网格路由 Pod CIDR 和单个节点的内部 IP。如果某个位置的节点使用了其他位置需要访问的私有子网（例如用于 kubelet 通信或 NodePort 访问），请为**该位置中的节点**添加 `kilo.squat.ai/allowed-location-ips` 注解：

```bash
# On all on-premise nodes (using a label selector) — expose the on-premise subnet to cloud nodes
kubectl annotate nodes -l topology.kubernetes.io/zone=on-prem kilo.squat.ai/allowed-location-ips=192.168.100.0/24
```

这会告知 Kilo 将指定 CIDR 加入该位置的 WireGuard 允许 IP 列表，使所有其他位置都能通过隧道路由到这些子网。

{{% alert title="警告" color="warning" %}}
请将此注解设置在**拥有待暴露子网的节点**（即该网络所在位置的节点）上，而**不是**设置在需要访问该子网的远程节点上。如果设置到错误的位置，Kilo 会在其他所有节点上创建将该 CIDR 流量导向 WireGuard 隧道的路由——包括通过二层网络直连该子网的节点，从而破坏同一位置节点间的本地连通性。

例如，如果云端节点使用 `10.2.0.0/24`，应将注解添加到**云端**节点。切勿将本地机房的子网（如 `192.168.100.0/23`）添加到云端节点——这会导致本地机房节点间的所有本地流量被劫持并绕行 WireGuard 隧道。
{{% /alert %}}

## 故障排查

### WireGuard 隧道未能建立
- 确认节点具有 `kilo.squat.ai/persistent-keepalive: "20"` 注解
- 确认节点具有 `kilo.squat.ai/location` 注解（而非仅设置了标签）
- 检查云防火墙是否放行 UDP 51820 入站流量
- 查看 Kilo 日志：`kubectl logs -n cozy-kilo <kilo-pod>`
- 若每 30 秒重复出现“WireGuard configurations are different”日志，说明缺少 `persistent-keepalive` 注解

### 非 Leader 节点不可达（`kubectl logs`/`exec` 超时）
- 确认云端网络接口已启用 IP 转发（Kilo Leader 转发流量所需）
- 检查 Kilo Pod 日志中是否出现 `cilium_tunl interface not found` 错误——这说明 Cilium 未启用 `enable-ipip-termination=true`（`cilium-kilo` 变体会自动完成此配置）
