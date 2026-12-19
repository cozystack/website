---
title: etcd 故障排查
linkTitle: etcd
description: 说明如何解决 etcd 相关问题与错误。
weight: 10
source_digest: sha256:0ccbaeb1cde9de4d691fbb88d72150501b85fb178805ed613266e36fa2a657f4
l10n: mt
translation_review: auto-reviewed
---


## 如何清理 etcd 状态

如需清除某个节点上的 etcd 状态，可以使用 `talm` 或 `talosctl` 执行以下命令：

{{< tabs name="etcd reset tools" >}}
{{% tab name="Talm" %}}

将 `nodeN` 替换为故障节点的配置文件名称，例如 `node0.yaml`：

```bash
talm reset -f nodes/nodeN.yaml --system-labels-to-wipe=EPHEMERAL --graceful=false --reboot
```

{{% /tab %}}

{{% tab name="talosctl" %}}
```bash
talosctl reset --system-labels-to-wipe=EPHEMERAL --graceful=false --reboot
```

{{% /tab %}}
{{< /tabs >}}

{{% alert color="warning" %}}
⚠️ 此命令将清除指定节点上的状态数据，请谨慎操作。
{{% /alert %}}
