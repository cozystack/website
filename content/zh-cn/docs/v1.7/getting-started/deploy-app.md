---
title: 5. 部署托管应用、虚拟机与租户 Kubernetes 集群
linkTitle: 5. 部署应用
description: 开始使用 Cozystack：部署虚拟机、托管应用以及租户 Kubernetes 集群。
weight: 50
source_digest: sha256:e3d696ae3e2deb52984abe365750b5138f1df47915f54c1bf08247a8ce09f6e7
l10n: mt
translation_review: auto-reviewed
---

## 目标

本指南将带你搭建运行典型 Web 应用所需的环境，包括常见的服务依赖——
PostgreSQL 和 Redis，全部部署在基于 Kubernetes 的 PaaS 框架 Cozystack 之上。

你将学会如何：

-   在租户中部署托管应用：PostgreSQL 数据库和 Redis 缓存。
-   创建托管 Kubernetes 集群、配置 DNS 并访问该集群。
-   将容器化应用部署到新建的集群中。

你无需具备深入的 Kubernetes 知识即可完成本教程——大多数步骤都可以通过 Cozystack Web 界面完成。

这是你在 Cozystack 上快速完成首次部署的捷径。
完成后，你将拥有一套可直接用于自有应用的运行环境，以及可供进一步扩展和向团队展示的坚实基础。

## 前置条件

开始之前，请确保：

-   **Cozystack 集群**已经[安装并运行](/docs/v1.7/getting-started/install-cozystack/)。
    你无需在基础设施层面执行任何安装或配置——
    本指南假定这部分工作已由你或团队其他成员完成。
-   **Tenant 与凭据：** 你必须拥有 Cozystack 中对应租户的访问权限，
    可通过 `kubeconfig` 文件或控制面板的 OIDC 登录方式访问。
    如果没有访问权限，请联系运维团队或参阅创建租户的相关指南。
-   **用于开发/测试的 DNS：** 要通过 HTTPS 访问已部署的应用，需要配置好 DNS 记录。
    建议使用泛域名（wildcard）DNS 记录，使用起来更为便捷。

> 🛠️ **CLI 为可选项。**
> 除非你有特别需求，否则无需使用 `kubectl` 或 `helm`。
> 所有主要步骤（例如创建 Kubernetes 集群和托管服务）都可以完全在 Cozystack 控制面板中完成。
> 唯一需要使用 CLI 的环节是将应用部署到 Kubernetes 集群。

## 1. 访问 Cozystack 控制面板

在浏览器中打开 Cozystack 控制面板，
地址通常为 `https://dashboard.<cozystack_domain>`。

根据 Cozystack 集群的认证配置方式，你将看到以下界面之一：

-   **OIDC 登录界面**：包含一个重定向至 Keycloak 的按钮。
-   **令牌登录界面**：需要你手动粘贴来自 kubeconfig 文件的令牌。

请在下方选择你的登录方式：

{{< tabs name="access_dashboard" >}}
{{% tab name="OIDC" %}}
点击 `OIDC Login` 按钮，
页面将跳转至 Keycloak 登录界面。

输入你的凭据并点击 `Login`。
如果配置无误，你将完成登录并自动跳转回控制面板。
{{% /tab %}}

{{% tab name="kubeconfig" %}}
此登录表单没有 `username` 字段，仅包含一个 `token` 输入框。
你可以从 kubeconfig 文件中获取该令牌。

1.  打开 kubeconfig 文件并复制令牌值（一长串字符）。
    请确保复制时不含多余的空格或换行符。
1.  将其粘贴到表单中并点击 `Submit`。

{{% /tab %}}
{{< /tabs >}}

登录后，控制面板会自动显示你的租户上下文。

你可能会看到 `ingress` 或 `monitoring` 等系统级应用已在运行——它们由集群管理员负责管理。
作为租户用户，你无法安装或修改这些应用，但你自己的应用会与它们一同运行在你的隔离租户环境中。

## 2. 创建托管 PostgreSQL

Cozystack 支持直接在硬件层置备托管数据库，以获得最佳性能。
每个数据库都创建在你的租户命名空间内，并可从你的嵌套 Kubernetes 集群中自动访问。

如果你熟悉 AWS RDS 或 GCP Cloud SQL 等服务，这里的体验非常相似——
不同之处在于它与 Cozystack 深度集成，并完全隔离在你自己的租户之内。

> 在整个教程中，你可以自由选择使用 Cozystack 控制面板（UI）或 `kubectl`：
>
> -   **Cozystack 控制面板**提供最快捷、最直观的体验——如果是初次使用 Cozystack，推荐选择此方式。
> -   **`kubectl`** 能让你深入了解托管服务在底层的部署机制。
>
> 虽然这两种方式都不是生产环境中部署服务的典型做法，
> 但它们都非常适合学习与实验，十分契合本教程。

### 2.1 部署 PostgreSQL

{{< tabs name="create_database" >}}
{{% tab name="Cozystack 控制面板" %}}

1.  打开 Cozystack 控制面板，进入 **Catalog** 选项卡。
1.  搜索 **Postgres** 应用卡片并点击，打开其内置文档。
1.  点击 **Deploy** 按钮打开部署配置页面。
1.  在 **`name`** 字段中填写 `instaphoto-postgres`。应用名称在租户内必须唯一，且**部署后无法更改**。
1.  检查其余参数。这些参数均已预填合理的默认值，保持不变即可。
    -    可以同时体验 **Visual editor** 和 **YAML editor**，两者随时可以切换。
    -    YAML 编辑器中包含行内注释以提供指引。
    -    如果对某些设置不确定，不必担心，大多数参数后续都可以更新。
1.  再次点击 **Deploy**，数据库将安装到你的租户命名空间中。


{{% /tab %}}

{{% tab name="kubectl" %}}
创建一个名为 `postgres.yaml` 的清单文件，内容如下：

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: postgres-instaphoto-dev
  namespace: tenant-team1
spec:
  chart:
    spec:
      chart: postgres
      reconcileStrategy: Revision
      sourceRef:
        kind: HelmRepository
        name: cozystack-apps
        namespace: cozy-public
      version: 0.10.0
  interval: 0s
  values:
    databases:
      myapp:
        roles:
          admin:
            - user1
    external: true
    replicas: 2
    resourcesPreset: nano
    size: 5Gi
    users:
      user1:
        password: strongpassword
```

使用以下命令应用清单：

```bash
kubectl apply -f postgres.yaml
```

> 💡 提示：你可以先通过控制面板部署 Postgres 应用来生成类似的清单，
> 再导出配置并按需编辑。
> 这在复现环境或实现自动化部署时非常实用。

{{% /tab %}}
{{< /tabs >}}


### 2.2 获取连接凭据

导航至 **Applications** 选项卡，找到并打开 `instaphoto-postgres` 应用。
待应用安装完成并就绪后，你可以在控制面板的 **Application Resources** 区域查看连接详情。

-   **Secrets** 选项卡包含你定义的每个用户的数据库密码。
-   **Services** 选项卡列出了内部服务端点：
    -   使用 `postgres-<name>-ro` 连接到**只读副本**。
    -   使用 `postgres-<name>-rw` 连接到**主（读写）实例**。

这些服务名称可在嵌套 Kubernetes 集群内部直接解析，可用于你的应用配置。

如果需要从集群外部连接数据库，可将 `external` 参数设为 `true` 以对外暴露。
这将创建一个名为 `postgres-<name>-external-write`、带有公网 IP 地址的 Service。

> ⚠️ **仅在确有必要时才启用外部访问。** 将数据库暴露到公网会引入安全风险，大多数情况下应当避免。

## 3. 创建缓存服务

从现在开始，你将使用租户凭据访问平台：
在 `kubectl` 中使用租户的 kubeconfig，并使用其中的令牌访问控制面板。

{{< tabs name="create_redis" >}}
{{% tab name="Cozystack 控制面板" %}}

1.  打开控制面板。
1.  按照与 PostgreSQL 相同的步骤操作，选择 Redis 应用。
1.  Redis 应用带有 `authEnabled` 参数，启用后会创建一个默认用户，这对我们的应用已经足够。
1.  参数配置完成后，点击 **Deploy** 按钮，应用将安装到你的租户中。

{{% /tab %}}
{{% tab name="kubectl" %}}

创建一个名为 `redis.yaml` 的清单文件，内容如下：

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: redis-instaphoto
  namespace: tenant-team1
spec:
  chart:
    spec:
      chart: redis
      reconcileStrategy: Revision
      sourceRef:
        kind: HelmRepository
        name: cozystack-apps
        namespace: cozy-public
      version: 0.6.0
  interval: 0s
  values:
    authEnabled: true
    external: false
    replicas: 2
    resources: {}
    resourcesPreset: nano
    size: 1Gi
```

然后应用该清单：

```bash
kubectl apply -f redis.yaml
```
{{% /tab %}}
{{< /tabs >}}

稍等片刻，Redis 应用就会安装到 `team1` 租户中。
生成的密码可在控制面板中查看。

{{< tabs name="redis_password" >}}
{{% tab name="Cozystack 控制面板" %}}

1.  以 `tenant-team1` 用户身份打开控制面板。
1.  点击左侧菜单中的 **Applications** 选项卡。
1.  找到 `redis-instaphoto` 应用并点击进入。
1.  密码显示在 **Secrets** 区域，并提供复制和显示按钮。

{{% /tab %}}
{{% tab name="kubectl" %}}

```bash
# Use the tenant kubeconfig
export KUBECONFIG=./kubeconfig-tenant-team1
# Get the password
kubectl -n tenant-team1 get secret redis-instaphoto-auth
```

{{% /tab %}}
{{< /tabs >}}

## 4. 部署嵌套 Kubernetes 集群

嵌套 Kubernetes 集群的创建方式与数据库和缓存相同，
但有以下几个重要事项需要注意：

-   **租户中必须启用 `etcd`**<br/>
    运行嵌套 Kubernetes 集群需要 `etcd` 服务，且该服务只能由 Cozystack 管理员启用。
-   **检查配额。**<br/>
    确保你的租户拥有足够的 CPU、内存和磁盘资源来创建并运行集群。
-   **选择合适的实例规格预设。**<br/>
    避免选择过小的规格预设。单个 Kubernetes 节点仅系统组件就会消耗约 2.5 GB 内存。
    例如，如果选择 4 GB 内存的预设，实际可供工作负载使用的内存仅有约 1.5 GB。
    4 GB 足够用于测试，但总体而言，配置**更少数量、更大内存的节点**通常优于配置大量极低内存的节点。
-   **按需启用 `ingress` 和 `cert-manager`。**<br/>
    如果你计划部署 Web 应用，通常需要 Ingress 和证书管理功能。
    在 Cozystack 中配置嵌套 Kubernetes 应用时，两者均可通过勾选复选框启用。

嵌套 Kubernetes 集群就绪后，你可以在控制面板中该应用页面的 **Secrets** 选项卡找到它的 kubeconfig 文件。
系统提供了多种选项：

-   **`admin.conf`**——用于访问新集群的标准 kubeconfig，
    你可以利用该配置创建其他 Kubernetes 用户。
-   **`admin.svc`**——与 `admin.conf` 使用相同的令牌，但 API 服务器地址设置为内部服务名称，
    适用于集群内部需要访问 API 的应用。
-   **`super-admin.conf`**——与 `admin.conf` 类似，但具备更高的管理权限，
    适用于故障排查和集群维护任务。
-   **`super-admin.svc`**——与 `super-admin.conf` 相同，但指向内部 API 服务器地址。

## 5. 更新 DNS 并访问集群

部署完成后，嵌套 Kubernetes 集群会自动从主集群申请一个浮动 IP 地址。

你可以通过以下两种方式之一查看分配的 DNS 名称和 IP 地址：
- 在控制面板中打开该集群的应用页面。
- 使用 `kubectl` 检查 Ingress 状态。

获取到正确的 DNS 名称和 IP 地址后，请更新 DNS 设置，将你的域名或子域名指向分配的 IP。

待 DNS 记录更新并生效后，即可使用下载的 kubeconfig 文件访问你的嵌套 Kubernetes 集群。

以下为配置和使用示例：

1.  将 `admin.conf` 的内容保存到文件中，例如 `~/.kube/kubeconfig-team1.example.org`：

    ```console
    $ cat ~/.kube/kubeconfig-team1.example.org
    apiVersion: v1
    clusters:
    - cluster:
        certificate-authority-data: LS0tL
        ...
    ```

1.  将 `KUBECONFIG` 环境变量指向该文件，并检查节点是否就绪：

    ```console
    $ export KUBECONFIG=~/.kube/kubeconfig-team1.example.org
    $ kubectl get nodes
    NAME                             STATUS   ROLES           AGE   VERSION
    kubernetes-dev-md0-vn8dh-jjbm9   Ready    ingress-nginx   29m   v1.30.11
    kubernetes-dev-md0-vn8dh-xhsvl   Ready    ingress-nginx   25m   v1.30.11
    ```

## 6. 使用 Helm 部署应用

至此，使用该集群的体验与任何标准 Kubernetes 环境完全一致。

你可以使用 `kubectl`、`helm` 或自己的 CI/CD 流水线来部署 Kubernetes 原生应用。

部署应用的步骤如下：

1.  更新 Helm chart 的 values 配置，填入数据库和缓存的正确凭据。
1.  运行标准的 Helm 部署命令，例如：

    ```bash
    helm upgrade --install <release-name> <chart-path> -f values.yaml
    ```

数据库、缓存等服务的名称无需添加 DNS 后缀，
在同一命名空间内可直接通过其服务名称访问。
