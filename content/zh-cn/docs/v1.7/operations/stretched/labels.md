---
title: 节点标签
linkTitle: 拓扑节点标签
description: 为节点打标签以帮助工作负载正确调度
weight: 20
aliases:
- /docs/v1.7/stretched/labels
source_digest: sha256:16904ee52c02447bec48734f6e64e3ac0a2cb57cbe17041288922dfc3cf699d6
l10n: mt
translation_review: auto-reviewed
---

## 拓扑标签的工作原理

在多个数据中心中运行 Kubernetes 集群时，明确哪些工作负载应该彼此靠近调度（例如数据库和后端应用），以及哪些工作负载应该分散调度（例如前端的多个副本、数据库副本或卷副本）至关重要。实现这一点的第一步就是为 Kubernetes 节点打标签。公有云通常使用 `zone`（可用区）和 `region`（区域）这两个术语。在 Kubernetes 中，标识地理位置最常见的方式是使用 `topology.kubernetes.io/zone` 和 `topology.kubernetes.io/region` 标签（或仅使用 zone 标签）。

## Talos 示例

虽然在其他 Kubernetes 发行版中标签通常需要手动设置，但在 Talos 中你可以用代码声明拓扑结构。

`talm` 配置示例：

`values.yaml`：

```yaml
nodes:
  node1:
    labels:
      topology.kubernetes.io/zone: "us-west-1"
      topology.kubernetes.io/region: "us-west"
  node2:
    labels:
      topology.kubernetes.io/zone: "us-east-1"
      topology.kubernetes.io/region: "us-east"
```

`_helpers.tpl`：

```helm
{{- $nodeLabels := .Values.nodes | dig (include "talm.discovered.hostname" .) "labels" nil }}
machine:
  {{- with $nodeLabels }}
  nodeLabels:
    {{- toYaml . | nindent 4 }}
  {{- end }}
```
