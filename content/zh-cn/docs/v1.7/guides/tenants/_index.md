---
title: 租户系统
description: 了解租户机制以及 Cozystack 如何借助它管理资源并提升安全性。
weight: 17
source_digest: sha256:bd139a76dc1165579cc5cb2e48605be051ba69989d3c38696b5050a2a676c50a
l10n: mt
translation_review: auto-reviewed
---

## 简介

Cozystack 中的**租户（tenant）**是隔离和安全的基本单位，类似于 Kubernetes 命名空间但具备更广的边界和能力。
每个租户代表一个拥有独立资源、网络和 RBAC（基于角色的访问控制）的隔离环境。
部分云服务商将类似概念称为“项目（projects）”。

Cozystack 管理员和用户可以从应用目录中使用 [Tenant 应用](/docs/v1.7/applications/tenant/)创建租户。
租户既可以通过 Cozystack 控制面板（UI）创建，也可以通过 `kubectl` 或直接调用 Cozystack API 创建。


### Tenant 嵌套

所有用户租户均隶属于基础 `root` 租户。
`root` 租户仅用于部署用户租户和系统组件。
所有用户侧应用都部署在各自对应的租户中。

租户支持继续向下嵌套：某个租户的管理员可以从 Cozystack 应用目录中以应用形式创建子租户。
父租户可以与子租户共享资源并监管其应用。
相应地，子租户也可以复用父租户提供的服务。

![租户层级结构图](./tenants1.png)


### 共享集群服务

租户中可以部署[集群服务](/docs/v1.7/operations/services/)。
集群服务是为租户和面向用户的应用提供核心基础设施能力的中间件服务。

`root` 租户默认拥有 `etcd`、`ingress` 和 `monitoring` 等一组服务。
下级租户既可以运行自己的集群服务，也可以直接访问父租户的集群服务。

例如，某位 Cozystack 用户创建了以下租户与服务：

- 在 `root` 租户内创建 Tenant `foo`，运行其独立的 `etcd` 和 `monitoring` 实例。
- 在 `foo` 租户内创建 Tenant `bar`，运行其独立的 `etcd` 实例。
- 在租户 `bar` 中部署一个 [Tenant Kubernetes 集群](/docs/v1.7/kubernetes/)和一个 [Postgres 数据库](/docs/v1.7/applications/postgres/)。

所有应用都需要 `ingress` 和 `monitoring` 等服务。
由于租户 `bar` 自身未部署这些服务，应用将自动使用上级租户的服务。

最终该配置的解析结果如下：

-   租户 Kubernetes 集群将其数据存储在租户 `bar` 自己的 `etcd` 服务中。
-   所有监控指标均采集至父租户 `foo` 的监控栈中。
-   外部流量通过部署在 `root` 租户中的公共 `ingress` 访问这些应用。

![租户服务共享示意图](./tenants2.png)


### 租户间网络隔离

每个租户命名空间都会通过 `tenant` chart 自动安装的 Cilium 网络策略与同级租户相互隔离。该隔离无法按租户关闭：早期的 `isolated` 字段已在 Cozystack v1.0 中移除。默认情况下，租户命名空间内的 Pod 也无法访问 `kube-apiserver`，或者在租户以 `etcd: true` 创建时访问该租户自带的 `etcd`——必须通过以下两个 Pod 标签之一显式放行：

-   `policy.cozystack.io/allow-to-apiserver: "true"`——允许访问集群内 Kubernetes API（适用于 Operator、控制面板等）。
-   `policy.cozystack.io/allow-to-etcd: "true"`——允许访问该租户自带的 etcd（仅在租户创建时启用了 `etcd: true` 时适用）。

完整示例请参阅升级说明中的[移除 Tenant `isolated` 标志](/docs/v1.7/operations/upgrades/#tenant-isolated-flag-removed)。


### 自定义 Tenant 服务

租户上的 `etcd`、`monitoring`、`ingress` 和 `seaweedfs` 开关会以*默认*配置安装对应服务。服务运行起来后，你可以通过编辑底层应用 CR 来修改其 spec——例如添加存储池、调整资源配额、将 SeaweedFS 拓扑切换为 `MultiZone` 等。父级 `Tenant` 执行调谐时，这些手动修改**不会**被覆盖。

操作分为两步：

1. 在租户上开启对应开关（在控制面板中勾选复选框，或在你使用 `kubectl` 应用的 Tenant `HelmRelease` 清单的 `spec.values` 下设置 `etcd: true` / `seaweedfs: true` 等）。Cozystack 会使用默认值创建对应的应用 CR。
2. 就地编辑该应用 CR。例如，为 `tenant-root` 中的 SeaweedFS 实例添加一个存储池：

   ```bash
   kubectl edit -n tenant-root seaweedfses.apps.cozystack.io seaweedfs
   ```

   或以非交互方式 patch：

   ```bash
   kubectl patch -n tenant-root seaweedfses.apps.cozystack.io seaweedfs \
     --type=merge -p '{"spec":{"volume":{"pools":{"ssd":{"diskType":"ssd","size":"50Gi"}}}}}'
   ```

同样的模式适用于所有租户级应用 CR：`etcd`、`monitoring`、`ingress`、`seaweedfs`。完整端到端示例（先在租户上启用 SeaweedFS，再自定义生成的 CR）请参阅 [SeaweedFS 存储池](/docs/v1.7/operations/services/object-storage/storage-pools/)。

{{% alert color="warning" %}}
切勿试图在租户创建*之前*通过提前应用 CR 清单来预配置租户级服务——这会触发 “namespace not found” 错误。同时，在 `Tenant` 资源本身中嵌套特定服务的字段（例如将 SeaweedFS 的 `pools` 写入 `Tenant` spec）也无法生效：租户级开关只是布尔值，每个服务的具体 spec 属于独立资源。请务必先开启开关，再编辑下游 CR。
{{% /alert %}}


### 唯一域名

每个租户都拥有自己的域名。
默认情况下（除非另行指定），租户会继承父租户的域名并以自身名称作为子域前缀。
例如，如果 `root` 租户的域名为 `example.org`，那么租户 `foo` 默认获得域名 `foo.example.org`。
不过，你也可以将其重新定义为其他域名，例如 `example.com`。

在该租户命名空间中创建的 Kubernetes 集群将获得形如 `kubernetes-cluster.foo.example.org` 的域名。


### Tenant 命名限制

Tenant 名称只能包含字母和数字。
与其他服务不同，租户名称不允许使用连字符（`-`）。
这一限制旨在确保租户、嵌套租户及其内部部署服务的命名保持一致且无歧义。

例如：

-   根租户名为 `root`，内部引用为 `tenant-root`。
-   用户租户名为 `foo`，对应命名空间为 `tenant-foo`。
-   但租户不能命名为 `foo-bar`，因为解析形如 `tenant-foo-bar` 的名称会产生歧义。

### Tenant 命名空间规则

每个租户对应一个 Kubernetes 工作负载命名空间。`root` 租户是特例，其命名空间硬编码为 `tenant-root`。
对于所有嵌套租户，其命名空间根据父租户的工作负载命名空间和自身名称按以下两条规则生成：

- 直接在 `tenant-root` 下创建的租户，其命名空间为 `tenant-<name>`，**不包含**父级的 `tenant-root-` 前缀。
- 在更深层级创建的租户，其命名空间为 `<parent-workload-namespace>-<name>`，即在父租户完整命名空间后追加子租户名称。

例如，从 `tenant-root` 开始：

| Tenant 路径              | 工作负载命名空间           |
| ---                     | ---                        |
| `root`                  | `tenant-root`              |
| `root/alpha`            | `tenant-alpha`             |
| `root/alpha/beta`       | `tenant-alpha-beta`        |
| `root/alpha/beta/gamma` | `tenant-alpha-beta-gamma`  |

创建新租户时，`tenant` Helm chart 和聚合 API 均遵循上述规则：

- [`packages/apps/tenant/templates/_helpers.tpl`](https://github.com/cozystack/cozystack/blob/main/packages/apps/tenant/templates/_helpers.tpl) 中的 Helm chart 辅助模板负责计算待安装子 release 的命名空间；
- [`pkg/registry/apps/application/rest.go`](https://github.com/cozystack/cozystack/blob/main/pkg/registry/apps/application/rest.go) 中的 `computeTenantNamespace` 函数将同一结果作为 `status.namespace` 发布在 `Tenant` CR 上。

由于租户名称本身被限制为仅含字母和数字（见上文 *Tenant 命名限制*），命名空间分段内部绝不会出现连字符。

{{% alert color="warning" %}}
Kubernetes 命名空间名称属于 RFC 1123 标签，长度不得超过 **63 个字符**。由于更深层级的租户会在其工作负载命名空间名中累加完整的祖先链路（如 `tenant-alpha-beta-gamma`），较长的租户名叠加较深的嵌套层数很容易触及这一上限。请合理规划租户层级：深层租户尽量使用短名称，或在必须使用长名称时减少嵌套深度。若计算出的名称超过 63 个字符，Kubernetes 将拒绝创建该命名空间，而对应的 `tenant` Helm release 会将该拒绝作为调谐失败暴露出来。
{{% /alert %}}

### 推导父子租户关系

下游集成系统（如自定义控制面板、审计工具、成本分摊任务、策略引擎等）有时需要遍历租户树以渲染面包屑导航、计算继承配置或限定查询范围。一个看似便捷的做法是按 `-` 拆分工作负载命名空间并去掉最后一段来推导父命名空间。这种做法目前之所以能奏效，仅仅是因为租户名限制为字母和数字使得 `-` 可以无歧义地分隔祖先分段，并且它隐含假设当前的命名空间生成规则永不改变。这两点都属于内部实现细节，而非稳定的外部契约。

真正稳定的契约是 `Tenant` 自定义资源本身。Cozystack 将每个 `Tenant` CR 存放在其父租户的工作负载命名空间中，因此：

- `Tenant` CR 的 **`metadata.namespace`** 即等于**父租户**的工作负载命名空间。这是指向父租户的可靠指针，无需做任何字符串解析。
- `Tenant` CR 的 **`status.namespace`** 即等于该租户**自身**的工作负载命名空间（存放该租户的应用、嵌套租户和 `HelmRelease`）。
- 要列出工作负载命名空间为 `N` 的租户的所有直接子租户，只需列出 `metadata.namespace == N` 的 `Tenant` CR。使用 `kubectl` 时，针对父租户的工作负载命名空间执行一条命令即可：

  ```bash
  kubectl get tenants --namespace <parent-workload-namespace>
  ```

  `tenants` 资源由 Cozystack 聚合 API（`apps.cozystack.io/v1alpha1`）提供，因此 `cozystack-api` 必须处于运行状态且客户端可访问。你可以运行 `kubectl api-resources --api-group apps.cozystack.io` 来确认当前 kubeconfig 上下文中可见该资源。

无论租户是 `tenant-root` 的直接子租户还是更深层级的后代，这种方式都完全稳定；即使未来命名空间命名规则发生调整，它也依然有效，因为它根本不依赖命名空间命名规则。


### 参考

负责租户管理的应用参数参考，请参阅 [`tenant`](/docs/v1.7/applications/tenant/#parameters)。
