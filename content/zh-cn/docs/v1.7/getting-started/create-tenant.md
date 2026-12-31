---
title: 4. 创建用户租户并配置访问权限
linkTitle: 4. 创建用户租户
description: 创建用户租户（Cozystack 中 RBAC 的基础），并通过控制面板和 Cozystack API 访问该租户。
weight: 40
source_digest: sha256:536ff3236c49f9128aa97c13e9491dfa38a8ab90aeb1f9ce4c6699b50395aa41
l10n: mt
translation_review: auto-reviewed
---

## 目标

在本步骤中，你将创建一个用户租户——供用户部署应用和虚拟机的隔离空间。
你还将获取租户凭据，并以拥有该租户访问权限的用户身份登录。

## 前置条件

开始之前，请确保：


-   已完成本教程的前序步骤，拥有一个正在运行的
    [Cozystack 集群](/docs/v1.7/getting-started/install-cozystack/)，
    并已配置好存储、网络和管理控制面板。
    
-   可以按照
    [教程上一步](/docs/v1.7/getting-started/install-cozystack/)中的说明访问控制面板。
    
-   如果使用 OIDC，必须先配置好用户和角色。
    关于内置 OIDC 服务器的详细用法，请参阅 [OIDC 指南](/docs/v1.7/operations/oidc/)。

在为 Cozystack [安装 Kubernetes](/docs/v1.7/getting-started/install-kubernetes/) 的过程中，
你应当已经获取了新集群的管理员 `kubeconfig` 文件。
请妥善保留该文件——后续故障排查时可能会用到。
不过，对于日常操作，建议创建用户专属凭据。


## 简介

租户是 Cozystack 中的隔离机制，
用于分隔不同客户、团队或环境。
每个租户都拥有独立的应用集合以及一个或多个嵌套 Kubernetes 集群。
Tenant 用户对其集群拥有完全访问权限。
你还可以根据需要为每个租户配置配额，以限制资源用量并防止过度消耗。

要深入了解租户，请阅读 [核心概念](/docs/v1.7/guides/concepts/#tenant) 指南。


## 创建 Tenant

租户是通过名为 `Tenant` 的 Cozystack 应用创建的。
安装完成后，Cozystack 会自带一个名为 `tenant-root` 的内置租户。
该根租户仅供平台管理员使用，且只应用于创建子租户。
虽然技术上可以在 `tenant-root` 中安装应用，
但在生产环境中**不建议**这样做。

{{< tabs name="create_tenant" >}}
{{% tab name="使用控制面板" %}}

1.  以 `tenant-root` 用户身份打开控制面板。
1.  确保当前上下文已设置为 `tenant-root`。
    如有需要，请切换上下文并刷新页面。
1.  导航至 **Catalog** 选项卡。
1.  搜索 **Tenant** 应用并打开它。
1.  阅读文档后，点击 **Deploy** 按钮进入参数配置页面。
1.  填写租户 `name`。
    这是唯一一个创建后无法修改的参数。
1.  （可选）在 `host` 中填写域名。
    该域名必须已存在，
    且租户用户需对该域名拥有足够权限以配置 DNS 记录。
    如果留空，域名将默认为 `<name>.<cozystack-domain>`。
1.  勾选复选框以安装系统级应用：`etcd`、`monitoring`、`ingress` 和 `seaweedfs`。
    Tenant 用户**无法**安装或卸载这些应用——只有管理员可以操作。

    嵌套 Kubernetes 需要启用 `etcd` 选项。
    在租户中安装 **Kubernetes** 应用之前，请务必勾选该选项。
    仅当你确定该租户不会使用嵌套 Kubernetes 时，才可禁用它。
1.  默认情况下未设置任何资源配额，
    即不限制资源用量。
    你可以定义配额以防止资源过度使用。
1.  点击 **Deploy <version>**，在根租户中安装该租户应用。

{{% /tab %}}

{{% tab name="使用 kubectl" %}}

为租户创建一个 HelmRelease 清单。你可以先通过控制面板生成一份清单作为起点：

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: tenant-team1
  namespace: tenant-root
spec:
  chart:
    spec:
      chart: tenant
      reconcileStrategy: Revision
      sourceRef:
        kind: HelmRepository
        name: cozystack-apps
        namespace: cozy-public
      version: 1.9.1
  interval: 0s
  values:
    etcd: true
    host: team1.example.org
    ingress: true
    monitoring: false
    resourceQuotas: {}
    seaweedfs: false
```

应用该清单：

```bash
# Use the kubeconfig for the root tenant
export KUBECONFIG=./kubeconfig-tenant-root
# Apply the manifest
kubectl -n tenant-root apply -f hr-tenant-team1.yaml
```

{{% /tab %}}
{{< /tabs >}}

{{% alert color="info" %}}
在 Cozystack v1.0 及以上版本中，Cilium 网络策略始终将同级租户彼此隔离——
控制面板表单和 HelmRelease 配置值中均不再包含 `isolated` 字段。
默认情况下，租户命名空间内的 Pod 也无法访问 `kube-apiserver`，
或者在租户以 `etcd: true` 创建时无法访问该租户自身的 `etcd`。
如需允许某个 Pod 访问这些路径，请分别为其添加标签
`policy.cozystack.io/allow-to-apiserver: "true"` 或
`policy.cozystack.io/allow-to-etcd: "true"`。
完整的对照表及实际示例请参阅升级说明中的
[Tenant `isolated` 标志已移除](/docs/v1.7/operations/upgrades/#tenant-isolated-flag-removed)。
{{% /alert %}}

你可以协助租户用户安装数据库应用或嵌套 Kubernetes 集群。
作为管理员，你可以在控制面板中切换上下文以访问任意租户。
而 Tenant 用户只能访问自己的租户及其子租户。


## 获取 Tenant Kubeconfig

Tenant 用户需要 kubeconfig 文件才能访问其 Kubernetes 集群。
获取方式取决于你的 Cozystack 环境中是否启用了 OIDC。

### 已启用 OIDC

你可以直接从控制面板获取 kubeconfig 文件，具体步骤参见
[OIDC 指南](/docs/v1.7/operations/oidc/enable_oidc/#step-4-retrieve-kubeconfig)。

### 未启用 OIDC

作为管理员，你需要从租户命名空间中提取服务账号令牌（service account token）。
保存该令牌的 Secret 与租户同名。

要获取名为 `team1` 的租户令牌，请运行：

```bash
kubectl -n tenant-team1 get secret tenant-team1 -o json | jq -r '.data.token | @base64d'
```

接下来，将该令牌填入 kubeconfig 模板，并将文件保存为 `kubeconfig-tenant-<name>.yaml`。

请务必同时将默认命名空间设置为该租户的名称。
如果未显式指定命名空间，许多 GUI 客户端会报权限错误。

在未启用 OIDC 的情况下，租户用户也可以使用同一令牌登录 Cozystack 控制面板。

### 获取嵌套 Kubernetes Kubeconfig

通常情况下，管理员**无需**为嵌套 Kubernetes 集群获取 kubeconfig 文件。

这些集群由租户用户在其自己的租户命名空间内安装，
Tenant 用户对其嵌套 Kubernetes 环境拥有完全控制权。

要访问嵌套 Kubernetes 集群，租户用户可以直接在控制面板中
对应应用的页面下载 kubeconfig 文件。
