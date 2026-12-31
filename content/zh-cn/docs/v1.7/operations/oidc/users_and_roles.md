---
title: 创建用户并分配角色
linkTitle: 用户与角色
description: 如何创建用户并为其分配角色
weight: 50
aliases:
- /docs/v1.7/oidc/users_and_roles
source_digest: sha256:256b79afbf8ec3be5ca16013aaf4755223fdf0ac000d2e983b38b59a99c329ef
l10n: mt
translation_review: auto-reviewed
---

创建用户并为其分配角色。

### 概述

从 1.6.0 版本起，在 Cozy 中创建租户时，Kubernetes 集群会自动创建对应的 Role、RoleBinding 以及 Keycloak 用户组。

创建用户的方法请参考以下文档：
[Keycloak 管理控制台文档](https://www.keycloak.org/docs/latest/server_admin/#using-the-admin-console)

## 为 Tenant 中的用户分配角色

1. **访问 Keycloak**：
   运行以下命令查看 Secret 以获取登录凭据：
   ```bash
   kubectl get secret keycloak-credentials -n cozy-keycloak -o yaml
   ```
   **Keycloak 地址**：
   Keycloak 地址与 Platform Package 中指定的 `publishing.host` 值相匹配。例如，如果你的 Package 包含：

   ```yaml
   spec:
     components:
       platform:
         values:
           publishing:
             host: "infra.example.org"
   ```

   那么 Keycloak 的访问地址为：`keycloak.infra.example.org`。

  {{% alert color="warning" %}}
  如果你计划将 Keycloak 与外部服务集成（无论是作为客户端还是作为身份提供商），你的 Keycloak 地址必须可从公网访问，并能被这些服务连通。
  {{% /alert %}}


## 为 Cozy 中的每个 Tenant 配置角色

### 集群范围
- **`cozystack-cluster-admin`**
  - 允许全部操作。

- **`cozystack-cluster-admin`**
  - 允许核心 API 组（`""`）中的全部操作
  - 允许 `helm.toolkit.fluxcd.io` 和 `apps.cozystack.io` 中 HelmRelease 的全部操作

### Tenant 范围
- **`tenant-abc-view`**
  - 对平台 API 资源的只读访问权限。
  - 查看日志的权限。

- **`tenant-abc-use`**
  - 包含以上所有权限
  - 虚拟机的 VNC 访问权限。

- **`tenant-abc-admin`**
  - 包含以上所有权限
  - 具备删除 Pod 的权限，以及 `tenant-abc-use` 的全部权限。
  - 具备创建、更新和删除平台 API 资源的权限（不含 `tenant`、`monitoring`、`etcd`、`ingress`）。

- **`tenant-abc-super-admin`**
  - 包含以上所有权限
  - 具备创建、更新和删除 `tenant`、`monitoring`、`etcd` 和 `ingress` 的权限。
