---
title: LINSTOR GUI
linkTitle: LINSTOR GUI
description: 启用并访问可选的 LINSTOR Web 控制台，用于管理存储节点、资源和卷。
weight: 40
aliases:
- /docs/v1.7/operations/storage/linstor-gui
source_digest: sha256:3b10c9a4607dc65e800d958de5f70982897115edc0cbdd344106e10ebd90cfd0
l10n: mt
translation_review: auto-reviewed
---

`linstor-gui` 软件包用于部署 [LINBIT 的 LINSTOR GUI](https://github.com/LINBIT/linstor-gui)——一款 Web 控制台，
可用于浏览和管理 LINSTOR 节点、资源定义、卷、存储池及快照。
该 UI 在集群内部使用 mTLS 代理 LINSTOR Controller 的 REST API，因此浏览器端不会暴露任何凭据。

该软件包为**可选启用**。CLI 工作流保持不变——启用 GUI 不会影响任何 LINSTOR 行为。

## 启用软件包

在 [平台 Package](/docs/v1.7/operations/configuration/platform-package/) 的 `bundles.enabledPackages` 中添加 `cozystack.linstor-gui`：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/bundles/enabledPackages/-", "value": "cozystack.linstor-gui"}]'
```

等待一分钟让平台 chart 完成调谐，然后验证 HelmRelease 是否已创建：

```bash
kubectl get helmrelease --namespace cozy-linstor linstor-gui
```

## 访问 UI

### 方式 1：受 Keycloak 保护的 Ingress（推荐）

启用 [OIDC 认证](/docs/v1.7/operations/oidc/) 后，可以在集群 Keycloak 域后方通过
`https://linstor-gui.<root-host>` 发布该 UI。
将 `linstor-gui` 添加到平台 Package 的 `publishing.exposedServices` 中：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/publishing/exposedServices/-", "value": "linstor-gui"}]'
```

{{% alert color="info" %}}
只有同时满足以下两个条件时才会创建 Ingress：`publishing.exposedServices` 中列出了 `linstor-gui`，
**并且**已启用 OIDC（`authentication.oidc.enabled: true`）。如果没有 Keycloak，
LINSTOR REST API 代理前端将缺少认证层，因此 chart 会刻意跳过 Ingress 的创建。
{{% /alert %}}

访问权限仅限 `cozystack-cluster-admin` Keycloak 组成员——即在宿主集群上拥有 cluster-admin RBAC 权限的同一用户组。
启用后，在浏览器中打开 `https://linstor-gui.<root-host>`，使用你的 Keycloak 凭据登录即可。

### 方式 2：端口转发

如需在不启用 Keycloak 的情况下临时访问，可转发该 `ClusterIP` Service：

```bash
kubectl -n cozy-linstor port-forward svc/linstor-gui 3373:80
```

然后打开 <http://localhost:3373>。
