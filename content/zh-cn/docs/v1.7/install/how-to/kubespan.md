---
title: 如何启用 KubeSpan
linkTitle: 启用 KubeSpan
description: 如何启用 KubeSpan。
weight: 120
source_digest: sha256:4a2278f89eeb5da9333faa864d7f9f8bf652c4e8643cbba3e9c2045f63159c40
l10n: mt
translation_review: auto-reviewed
---

Talos Linux 为集群提供全互联（full-mesh）WireGuard 网络。

要启用此功能，需要在 Talos Linux 配置中启用 [KubeSpan](https://www.talos.dev/{{< version-pin "talos_minor" >}}/talos-guides/network/kubespan/) 和 [Cluster Discovery](https://www.talos.dev/{{< version-pin "talos_minor" >}}/kubernetes-guides/configuration/discovery/)：

```yaml
machine:
  network:
    kubespan:
      enabled: true
cluster:
  discovery:
    enabled: true
```

由于 KubeSpan 会将流量封装到 WireGuard 隧道中，还需要为 Kube-OVN 配置更低的 MTU 值。

为此，请在平台 Package 的 `networking` 组件中添加以下配置：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  # ...
  components:
    networking:
      values:
        kube-ovn:
          mtu: 1222
```
