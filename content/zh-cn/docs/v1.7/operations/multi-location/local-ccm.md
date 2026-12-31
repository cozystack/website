---
title: 本地云控制器管理器
linkTitle: 本地 CCM
description: 面向多地域集群的节点 IP 探测与生命周期管理。
weight: 15
source_digest: sha256:2be33ce0dd2dd61025a250708d69c719a9762322485df185ffc2af181bfcad00
l10n: mt
translation_review: auto-reviewed
---

`local-ccm` 包为自管理集群提供轻量级的云控制器管理器（Cloud Controller Manager）。
它负责节点 IP 探测与节点生命周期管理，无需依赖外部云提供商。

## 功能说明

- **外部 IP 探测**：通过 `ip route get` 探测每个节点的外部 IP（默认目标地址：`8.8.8.8`）
- **节点初始化**：移除 `node.cloudprovider.kubernetes.io/uninitialized` 污点，使 Pod 可以正常调度
- **节点生命周期控制器**（可选）：通过 ICMP ping 监控处于 NotReady 状态的节点，并在超过可配置超时时间后将其移除

## 安装

```bash
cozypkg add cozystack.local-ccm
```

## Talos 机器配置

集群中的所有节点（包括控制平面节点）都必须设置 `cloud-provider: external`，以使 kubelet 将节点初始化工作交由云控制器管理器处理：

```yaml
machine:
  kubelet:
    extraArgs:
      cloud-provider: external
```

{{% alert title="重要" color="warning" %}}
集群中的**所有**节点（包括控制平面节点）都必须包含 `cloud-provider: external` 配置。缺少该配置时，cluster-autoscaler 将无法把 Kubernetes 节点与云提供商实例（例如 Azure VMSS）匹配起来。
{{% /alert %}}
