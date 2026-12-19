---
title: 公网环境下的 Kubernetes 部署
linkTitle: 使用公网部署
description: ''
weight: 110
source_digest: sha256:fb88847709df7ad08c5f6e79e8fab4ee7ea3cefa06463cead2dbb34b56cbf3d1
l10n: mt
translation_review: auto-reviewed
---

Cozystack 所需的 Kubernetes 集群可以仅使用公网进行部署：

-   管理节点和工作节点均配备公网 IP 地址。
-   工作节点直接通过公共互联网连接到管理节点，无需私有内网或 VPN。

此架构不推荐用于生产环境，但当托管环境限制导致无法配置私有网络时，可用于研究和测试。

使用 `talosctl` 部署时，可在节点配置文件中添加以下内容以启用该配置：

```yaml
cluster:
  controlPlane:
    endpoint: https://<MANAGEMENT_NODE_IP>:6443
```

使用 `talm` 时，将相同内容追加到第一个节点配置文件（例如 `nodes/node1.yaml`）末尾。
