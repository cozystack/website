---
title: Flux CD 故障排查
linkTitle: Flux CD
description: 说明如何解决 Flux CD 错误。
weight: 10
source_digest: sha256:7dfe96e6d8d17ca1d0138fba46028f5fe99738732948de7821a632f32a6340d3
l10n: mt
translation_review: auto-reviewed
---

## 诊断 `install retries exhausted` 错误

有时可能会遇到如下错误：

```console
# kubectl get hr -A -n cozy-dashboard dashboard
NAMESPACE          NAME          AGE   READY   STATUS
cozy-dashboard     dashboard     15m   False   install retries exhausted
```

可以通过查看事件来排查原因：

```bash
kubectl describe hr -n cozy-dashboard dashboard
```

如果显示 `Events: <none>`，请先挂起再恢复该发布版本：

```bash
kubectl patch hr -n cozy-dashboard dashboard -p '{"spec": {"suspend": true}}' --type=merge
kubectl patch hr -n cozy-dashboard dashboard -p '{"spec": {"suspend": null}}' --type=merge
```

然后再次查看事件：

```bash
kubectl describe hr -n cozy-dashboard dashboard
```
