---
title: Piraeus 自定义资源故障排查
linkTitle: Piraeus：自定义资源卡住
description: 说明如何解决 Piraeus 自定义资源卡住的问题。
weight: 150
source_digest: sha256:70c34d59f75cba926fc6ca60ceefe9ec754f4bfdee2fc0a1e7aae249e4d905c6
l10n: mt
translation_review: auto-reviewed
---

## 简介

Piraeus 自定义资源包括以下几种：

* `LinstorCluster`
* `LinstorSatellite`
* `LinstorSatelliteConfiguration`
* `LinstorNodeConnection`

Piraeus 控制器会保护这些资源，防止意外修改或误删。
当你删除某个资源时，控制器会先确保所有下游资源都已被删除。

然而，Webhook 的默认配置是在 Webhook 本身出现异常时拒绝一切变更。
在系统状态不稳定的情况下，Webhook 可能会频繁异常，且缺乏有用的堆栈日志。

## 禁用 Webhook

如果你在修复 CR 时遇到“不可编辑”的情况，需要先禁用 Webhook，必要时也应一并禁用 operator 本身。

以下是两种常用的禁用 Webhook 方式：

-   如果你使用 GitOps 系统管理 Piraeus 安装，可以先暂停该发布版本的同步，然后直接删除 Webhook 配置。
    恢复 GitOps 同步后，系统会自动重建该 Webhook 配置。
-   如果该 Webhook 是手动安装的且你不希望直接删除它，可以临时“破坏”其选择器使其不生效。

示例：

```bash
kubectl edit validatingwebhookconfigurations/piraeus-operator-validating-webhook-configuration
```

在编辑器中，将所有 `- linstor*` 替换为 `- xlinstor`。
操作完成后，再以同样方式还原配置：
例如在 Vim 中依次执行 `%s/- linstor/- xlinstor/g` 和 `%s/- xlinstor/- linstor/g`。

注意：切勿永久禁用 Webhook，它的存在有其安全保护意义。

## 禁用控制器

Piraeus 控制器不仅会监听自身的 CR，还会在必要时自动更新它们。
在大多数情况下，你也应该将其一并禁用。
特别需要注意的是，它会持续根据 `LinstorSatelliteConfiguration` 重建 `LinstorSatellite`。

要禁用控制器，请将其 Deployment 缩容至 0：

```bash
kubectl -n storage scale deployment piraeus-operator-controller-manager --replicas=0
``` 

维护完成后，将其恢复为 1 个副本：

```bash
kubectl -n storage scale deployment piraeus-operator-controller-manager --replicas=1
```

## 移除 Finalizer

每个 Piraeus CR 都带有 finalizer；在禁用控制器后，这些 finalizer 显然无法正常处理。
如果你打算删除某个 CR，请按常规方式手动移除其 `finalizers` 字段。
