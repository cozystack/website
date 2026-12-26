---
title: Gateway API
linkTitle: Gateway API
description: 单租户 Gateway API 入口——TenantGateway CRD、GatewayClass 选择、基于命名空间标签的继承机制、cert-manager 集成、TLS 终止、透传与边缘模式以及两组安全模型。
weight: 15
source_digest: sha256:4087c04c66347a9cee4799bd9f86d850b7ad005b6b0070a2f9b8d12661df8986
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 提供 Gateway API 支持，作为 ingress-nginx 的按需启用替代方案。启用后，通过 `tenant.spec.gateway: true` 显式选择启用的租户会在其自身命名空间中实例化一个专属的 `Gateway`——在使用内置 Cilium 类时，这意味着获得独立的 LoadBalancer Service 和 LB IP，而在 ACME 证书模式下还会获得独立的单租户 Issuer 和 Certificate。如果某个类的提供方采用其他方式（例如出站隧道）发布 Gateway，则可能两者都不创建。租户树中的其他所有租户均通过拥有 Gateway 的最近祖先租户发布服务——其形态与现有的 `_namespace.ingress` 继承机制一致。

chart 本身并不直接渲染 `Gateway`、`Issuer` 或 `Certificate` 资源，而是为每个启用的租户渲染一个 `gateway.cozystack.io/v1alpha1 TenantGateway` CR，再由 `cozystack-controller` 负责调谐下游的所有 Gateway API 和 cert-manager 对象。这样可以避免由路由驱动的动态监听器实例化在 `Gateway.spec.listeners` 上引发 Helm 与控制器之间的竞态冲突。

本文档涵盖架构设计、继承模型、GatewayClass 选择、证书模式选择（默认 HTTP-01、按需启用 DNS-01 通配符、运维人员提供的通配符 Secret，或在类提供方边缘终止 TLS）、两组安全模型，以及从 ingress-nginx 迁移的完整路径。

Gateway API 与 ingress-nginx 可在同一集群中共存——两种模式按服务或按租户选择，而非全局切换。现有集群升级时 `gateway.enabled=false`，不会产生任何行为变化。

### Tenant API 接口

Cozystack 中的租户完全通过 `cozystack-api` 提供的 `apps.cozystack.io/*` 资源与平台交互；租户 RBAC 不授予对 `gateway.networking.k8s.io/*`、核心 `Namespaces` 或 `cozystack.io/Package` 的写权限。[安全模型](#security)一节说明了各准入层如何围绕这一约束构建。

## 架构

### 调谐流程

```mermaid
flowchart TD
    CHART["extra/gateway chart<br/>(invoked by apps/tenant when<br/>tenant.spec.gateway=true)"]
    CR["TenantGateway CR<br/>(gateway.cozystack.io/v1alpha1)"]
    CTRL["cozystack-controller<br/>(TenantGatewayReconciler)"]
    GW["Gateway<br/>(per-tenant, dynamic listeners)"]
    ISS["Issuer<br/>(per-tenant ACME account,<br/>ACME modes only)"]
    CERT["Certificate(s)<br/>HTTP-01: per-listener<br/>DNS-01: single wildcard + per-child SANs<br/>existingSecret: none minted<br/>edge: none minted"]
    REDIR["HTTPRoute<br/>(http→https redirect, owned)"]
    NSLBL["Namespace label patching<br/>(namespace.cozystack.io/gateway on attachedNamespaces)"]
    HTR["HTTPRoute / TLSRoute<br/>(app-owned, watched)"]

    CHART -->|renders| CR
    CR --> CTRL
    CTRL -->|materialises| GW
    CTRL -->|materialises| ISS
    CTRL -->|materialises| CERT
    CTRL -->|materialises| REDIR
    CTRL -->|patches| NSLBL
    HTR -.->|hostnames feed listener set| CTRL
```

控制器执行以下职责：

- 根据 `TenantGateway.spec` 实例化 `Gateway`、重定向 HTTPRoute，以及（在 ACME 证书模式下）单租户 `Issuer` 和 `Certificate`。在 `existingSecret` 模式下，它既不签发 Issuer 也不签发 Certificate，而是将监听器指向运维人员提供的 Secret。在 `edge` 模式下，它也不渲染重定向 HTTPRoute，并会删除先前由其拥有的重定向路由。
- 全集群监听 `HTTPRoute` 和 `TLSRoute` 资源。在 HTTP-01 模式下，针对附加到该 Gateway 的 `HTTPRoute` 所声明的每个主机名，除非该主机名由 TLS 透传监听器承接，否则控制器会追加一个逐应用 HTTPS 监听器和一个逐应用 `Certificate`。仅由 `TLSRoute` 声明的主机名两者都不会生成，因为其后端会提供自己的证书。
- 在 DNS-01 模式下，控制器会列出带有 `namespace.cozystack.io/gateway = <owner>` 的命名空间并读取其 `namespace.cozystack.io/host`，为通过此 Gateway 继承的每个子租户向通配符 `Certificate` 扩展 `<child-apex>` 和 `*.<child-apex>` SAN，并为每个继承子租户添加一个 `*.<child-apex>` HTTPS 监听器。
- 为 `TenantGateway.spec.attachedNamespaces` 中的每个命名空间（即通过该 Gateway 发布的 `cozy-*` 系统命名空间）打上 `namespace.cozystack.io/gateway = <owner>` 标签。该补丁同时附带 `cozystack.io/gateway-attached-by` 注解，以便控制器区分哪些标签由自己写入、哪些归 `apps/tenant` chart 所有——由 chart 写入的标签绝不会被触碰。当命名空间从 `attachedNamespaces` 移除时，控制器写入的标签会被自动回收。
- 在 HTTP-01 模式下解决跨命名空间的主机名冲突：`cozy-*` 命名空间（集群管理员管理的平台服务）优先于租户命名空间；落败方会在 `Status.Parents` 中收到由本控制器写入的 `HostnameConflict` 状态条件。其余模式不收集主机名声明，因此不进行冲突裁决，也不会写入路由状态条件。
- 拒绝静默接管已存在、与控制器派生名称相同但没有指向该 TenantGateway 的 `OwnerReference` 的 `Gateway`、`Issuer`、`Certificate` 或重定向 `HTTPRoute` 对象。运维人员会看到明确的 `Ready=False/ReconcileError` 状态，而不会导致手工固定的配置被意外覆盖。

### 流量路径

```mermaid
flowchart LR
    CLIENT["External client"]
    LB["Cluster LB allocator<br/>(MetalLB / Cilium LB-IPAM /<br/>robotlb / externalIPs)"]
    ENV["cilium-envoy DaemonSet<br/>(L7 termination / L4 passthrough)"]
    GW["Gateway 'cozystack'<br/>(owning tenant namespace)"]
    HTR["HTTPRoute<br/>dashboard, keycloak, harbor, bucket, ..."]
    TLR["TLSRoute<br/>kubernetes-api, vm-exportproxy,<br/>cdi-uploadproxy"]
    CM["cert-manager<br/>(per-tenant Issuer + Certificate(s),<br/>ACME modes only)"]
    SVC["Service<br/>(backend)"]

    CLIENT -->|DNS → LB IP| LB
    LB --> ENV
    ENV --> GW
    GW --> HTR
    GW --> TLR
    HTR --> SVC
    TLR --> SVC
    CM -.->|"issues Certificate(s)"| GW
```

- **`GatewayClass`** 按 TenantGateway 配置，但租户 Gateway 可选的类受平台约束。除非租户另行指定，否则默认使用 `gateway.className`（默认为 `cilium`）；租户可通过 `tenant.spec.gatewayClass` 指定类，但只能选择当前默认值或 `gateway.tenantSelectableClasses` 允许的类（默认为空）。所选类还决定了 TLS 是由 Gateway 自身终止还是交给类提供方处理——配置项见[启用 Gateway API](#enabling-gateway-api)，边缘终止场景见 [edge（由类提供方终止 TLS）](#edge-tls-terminated-by-the-class-provider)。
- **每个拥有 Gateway 的租户在其命名空间内拥有一个 `Gateway`**。所有继承子租户的 HTTPRoute / TLSRoute 通过跨命名空间 ParentRef 挂载到同一个 Gateway，不存在跨 Gateway 合并。
- **Envoy** 以 Cilium DaemonSet（`cilium.envoy.enabled=true`）形式运行，同时负责 TLS 终止（HTTPS 监听器）和 TLS 透传（面向 kube-apiserver 以及 KubeVirt 虚拟机导出 / CDI 上传代理的专用逐服务监听器）。全新安装的 Cozystack 默认开启 `envoy.enabled=true`；对于显式配置过 Cilium values 的存量集群，升级并在开启 `gateway.enabled` 之前应确认该标志已打开。
- **LoadBalancer IP**——对于数据平面需要入站地址的类（内置 Cilium 类即属于此类）——由集群管理员在平台层配置的任意 LB 分配机制负责分配，与现行 ingress-nginx 一致。通过出站连接访问集群的类则完全不申请地址。Cozystack 默认安装 MetalLB，但不会从租户 chart 中渲染任何 `IPAddressPool` / `L2Advertisement` / `BGPAdvertisement` / `CiliumLoadBalancerIPPool`。管理员应根据环境对接合适的分配器（采用 L2/BGP 的 MetalLB 地址池、带 announcer 的 Cilium LB-IPAM、面向 Hetzner Robot 集群的 [robotlb](https://github.com/aenix-io/robotlb)，或手动通过 `Service.spec.externalIPs` 固定地址）。租户 API 保持与底层机制解耦——Tenant CR 上没有 `gatewayIP` 字段。如需固定特定地址，运维人员可以预先创建带有 `loadBalancerIP` 的 LoadBalancer Service，或向租户提供管理员管理的具名地址池引用。
- **`externalTrafficPolicy`**：支撑 Gateway 的 LoadBalancer Service 由 Cilium 创建并使用 Kubernetes 默认值（`Cluster`），因此外部客户端的源 IP 会被 NAT 为接收节点的 IP。在设置 `publishing.externalIPs` 时（常见的裸金属安装方式），传统 ingress-nginx 路径的行为完全相同，因为宿主 Ingress Service 此时是携带 `spec.externalIPs` 且 `externalTrafficPolicy: Cluster` 的 `ClusterIP`。仅当 `publishing.externalIPs` 留空时，ingress-nginx 才会保留源 IP：此时 Service 为 `externalTrafficPolicy: Local` 的 `LoadBalancer`，并将 LB IP 约束到运行 Ingress Pod 的节点。如果运维人员需要为 Gateway API 流量保留源 IP，必须自行修补该 Service，或在其前端部署支持 PROXY-protocol 的上游 LB。

### 租户 Gateway 的监听器布局

在除 [edge](#edge-tls-terminated-by-the-class-provider) 以外的所有证书模式下，租户 Gateway 都会实例化一个 HTTP 监听器：

| # | 名称 | 协议 | 端口 | 主机名 | 用途 |
| --- | --- | --- | --- | --- | --- |
| 1 | `http` | `HTTP` | 80 | 无（通配） | ACME `/.well-known/acme-challenge/*` 以及 HTTP→HTTPS 重定向 HTTPRoute——除 [edge](#edge-tls-terminated-by-the-class-provider) 外，只要存在该监听器的证书模式均会渲染此重定向路由；ACME 验证路径仅在 ACME 模式下使用 |

此外，还会根据证书模式渲染 HTTPS 监听器：

- **HTTP-01 模式（默认）：** 针对附加的 `HTTPRoute` 所声明的每个主机名创建一个 HTTPS 监听器，命名为 `https-<first-label>-<8-hex>`。由 TLS 透传监听器承接的主机名归该监听器保留，不会生成 HTTPS 监听器（见 [TLS 透传](#tlsroute-tls-passthrough)）；仅由 `TLSRoute` 声明的主机名同样不会生成。其余每个被声明的主机名均只生成一个监听器和一张证书，归赢得该主机名的路由所有；在跨命名空间竞争中落败的路由会被[冲突裁决](#hostnameconflict-resolution)标记为 `Accepted=False`（而非被拒绝创建），该主机名本身仍正常提供服务。十六进制后缀取自**小写**主机名 `sha256` 摘要的前 32 位，因此首标签相同但完整域名不同的主机名（例如 `harbor.foo.example.com` 与 `harbor.alice.example.com`）会获得互不冲突的监听器名称。每个监听器的 `tls.certificateRefs` 指向自动签发的逐监听器 `Certificate`，命名为 `<tgw>-<first-label>-<8-hex>-tls`。
- **DNS-01 模式（按需启用）：** 创建 `https`（`*.<owner apex>`）和 `https-apex`（`<owner apex>`）监听器，共用单张通配符 Certificate；此外为每个继承子租户的顶级域名创建一个 `https-child-<first-label>-<8-hex>` 监听器（引用同一张通配符证书，其 dnsNames 会扩展加入 `<child-apex>` 和 `*.<child-apex>` SAN）。
- **existingSecret 模式（运维人员提供的通配符证书）：** 监听器集合与 DNS-01 相同——`https`（`*.<owner apex>`）、`https-apex`（`<owner apex>`）以及每个继承子租户的 `https-child-<first-label>-<8-hex>`——区别在于所有 `tls.certificateRefs` 均指向 `publishing.certificates.wildcardSecretName` 指定的运维人员 Secret，且不会为它们签发任何 `Certificate`。
- **[edge 模式](#edge-tls-terminated-by-the-class-provider)：** 不创建任何 HTTPS 监听器。Gateway 仅监听 80 端口，包含 `edge`（`*.<owner apex>`）、`edge-apex`（`<owner apex>`）以及每个继承子租户的 `edge-child-<first-label>-<8-hex>`，既不渲染上表中的无主机名 `http` 监听器，也不渲染任何透传监听器。

另外，在除 edge 外的所有模式下，发布租户上的每个 TLS 透传服务会额外生成一个监听器（见 [TLS 透传](#tlsroute-tls-passthrough)），`TenantGateway` 的 `tlsPassthroughListeners` 中每个条目也会额外生成一个监听器（见[原生端口上的 TLS 透传](#tls-passthrough-on-native-ports)）。

监听器的 `allowedRoutes.namespaces` 根据监听器角色采用两种不同的选择器：

- **HTTPS 和 TLS 透传监听器——以及在 [edge](#edge-tls-terminated-by-the-class-provider) 模式下替代它们的 80 端口 `edge*` 监听器**——匹配 `namespace.cozystack.io/gateway` 标签，允许任何标签值等于拥有者租户命名空间名（例如 `tenant-root`、`tenant-alice`，即完整命名空间名而非裸租户名）的命名空间挂载路由。这就是继承机制的核心枢纽：每个继承子租户的命名空间都带有相同的标签值（由 `apps/tenant` chart 写入），`attachedNamespaces` 中的 `cozy-*` 系统命名空间也会由控制器打上相同标签。
- **纯 HTTP 监听器（80 端口）** 在内置 `kubernetes.io/metadata.name` 标签上使用更严格的白名单——仅允许拥有者租户自身命名空间（控制器拥有的重定向 HTTPRoute 所在处）和 `cozy-cert-manager`（HTTP-01 ACME 验证 HTTPRoute 所在处）。因此，按主机名挂载到 Gateway 的应用 HTTPRoute 无法绑定到 80 端口对外提供明文服务。该监听器及其安全保障仅存在于非 edge 模式：[edge](#edge-tls-terminated-by-the-class-provider) Gateway 没有无主机名的 80 端口监听器，其渲染的 80 端口监听器带有宽范围选择器，以便按设计承载应用路由。

443 端口监听器将 `allowedRoutes.kinds` 限定为 `HTTPRoute` 和 `TLSRoute`（在每个监听器上同时列出两者，以避免 Cilium 将监听器合并），因此 `GRPCRoute`、`TCPRoute` 和 `UDPRoute` 均无法挂载到 443 端口。80 端口监听器不设置 `allowedRoutes.kinds`，对于 HTTP 监听器而言这意味着同时允许 `GRPCRoute`，因此路由主机名 VAP 也一并覆盖了 `GRPCRoute`（见[安全模型](#security)中的第 5 层）。

## 启用 Gateway API

Gateway API 在两个层级上按需启用，且二者相互独立、无严格先后依赖：`gateway.enabled` 将平台自身发布的服务切换至 Gateway API，而 `tenant.spec.gateway` 则为单个租户实例化专属 Gateway。二者均可单独设置，默认值均为 `false`，升级不会静默切换租户。

### 1. 平台级开关

在 `cozystack.cozystack-platform` Package 上设置 `gateway.enabled: true`。完整的 `gateway.*` 与 `publishing.certificates.dns01.*` 配置表请参阅[平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/)。

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full
  components:
    platform:
      values:
        publishing:
          host: example.org
        gateway:
          enabled: true
          attachedNamespaces:
            - cozy-cert-manager
            - cozy-dashboard
            - cozy-keycloak
            - cozy-system
            - cozy-harbor
            - cozy-bucket
            - cozy-kubevirt
            - cozy-kubevirt-cdi
            - cozy-monitoring
            - cozy-linstor-gui
            - default
```

列表中包含 `default` 命名空间，是因为 Kubernetes API 的 `TLSRoute`（由 cozystack-api 包提供）必须与其指向的 `kubernetes` Service 位于同一命名空间，而该 Service 始终位于 `default`。

开启 `gateway.enabled=true` 会联动以下三项变更：

- cert-manager 的 `ClusterIssuer.spec.acme.solvers` 从 `http01.ingress.ingressClassName` 切换为挂载到发布租户 Gateway 的 `http01.gatewayHTTPRoute`。
- 暴露服务的模板（dashboard、keycloak、grafana、alerta）停止渲染 `Ingress`，改为渲染 `HTTPRoute`。
- TLS 透传服务（cozystack-api、vm-exportproxy、cdi-uploadproxy）停止渲染 `Ingress`，改为渲染挂载到专用 Passthrough 监听器的 `TLSRoute`。

`attachedNamespaces` 列表指明了应通过拥有者租户 Gateway 发布路由的 `cozy-*` 系统命名空间。控制器会为列表中每一项打上 `namespace.cozystack.io/gateway = <owner>` 标签，使其路由通过监听器的 `allowedRoutes` 选择器检查。列表中也可以包含 Tenant 命名空间（`tenant-*`）——它们只是与 `cozy-*` 条目一样获得该标签。该静态列表并非跨租户劫持的防线；相关防护由[安全模型](#security)中的第 1、2、4、5 层负责。

另外三个 `gateway.*` 配置项限定了租户 Gateway 可以落地的 `GatewayClass`：

| 配置项 | 默认值 | 含义 |
| --- | --- | --- |
| `gateway.className` | `cilium` | 租户未另行指定时，每个租户 Gateway 默认使用的类。 |
| `gateway.tenantSelectableClasses` | `[]` | 允许租户自行指定的额外类名列表。为空表示租户只能使用默认类。 |
| `gateway.edgeTerminatedClasses` | `[]` | 提供方在 Gateway 上游终止 TLS 的类名列表。某类位于此列表中，是使租户进入 [`edge` 证书模式](#edge-tls-terminated-by-the-class-provider)的唯一条件。 |

这三个值通过平台 values 通道传递给单租户 gateway chart。两个列表在传递时以逗号拼接，因此包含逗号的名称会在平台渲染阶段被拒绝，而不会被静默拆成两个名称。

这三个配置项均不依赖 `gateway.enabled`。该标志是独立开关，用于将平台自身发布的服务从 Ingress 迁移到 Gateway API，并将 ACME `ClusterIssuer` 的 HTTP-01 solver 指向发布租户的 Gateway。租户 Gateway 的创建仅由 `tenant.spec.gateway` 控制。

将某个类列入 `gateway.edgeTerminatedClasses` 是对该类能力的声明，平台不会对其加以校验。若将内置的 `cilium` 类放入该列表，其 Gateway 就会在公网地址上以纯 HTTP 提供所有应用主机名，既无重定向也无证书。请仅将确实在 Gateway 前端终止 TLS 的提供方类列入此列表。

系统同样不会核对这些名称是否对应集群实际安装的类——在填写上述三个配置项前，请先执行 `kubectl get gatewayclass`。各类不匹配情况的表现见[配置了集群未安装的 GatewayClass 名称](#gatewayclass-names-that-match-no-installed-class)。

### 2. 单租户 Gateway

仅当租户通过 `tenant.spec.gateway: true` 显式申请时，该租户才会获得自己的 `TenantGateway` CR——并由控制器实例化专属 `Gateway`，以及在 ACME 模式下生成专属 `Issuer` 和 `Certificate`。该 Gateway 是否同时获得 `LoadBalancer` Service 取决于类控制器，而非本控制器：内置 Cilium 类会创建它，而[边缘终止](#edge-tls-terminated-by-the-class-provider)类则未必。租户树中的其他租户均通过拥有 Gateway 的最近祖先租户发布服务——与现有的 `_namespace.ingress` 继承形态一致。默认未设置 `gateway`，解析为 `false`（继承）。

以下场景适合选择独立 Gateway：

- 租户需要独立的 LB IP（DNS 已固定指向特定地址，或防火墙规则基于该地址配置）；
- 租户的顶级域名并非从父租户派生（运维人员设置了独立的 `tenant.spec.host` 如 `customer1.example` 而非子域名——祖先的通配符证书与 Issuer 无法覆盖它）；
- 租户希望拥有独立的 ACME 账号 / Issuer（独立的速率限制配额或不同的证书颁发机构）。

否则保持 `gateway` 未设置以沿用继承即可。

```yaml
# Tenant 'alice' under tenant-root: apex is derived as alice.<parent apex>,
# inherits the parent's Gateway. No separate LB IP, no separate Issuer.
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: alice
  namespace: tenant-root
spec: {}
```

```yaml
# Tenant 'acme' with a fully independent apex: must opt in to own a
# Gateway, because the parent's cert/Issuer can't cover customer1.example.
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: acme
  namespace: tenant-root
spec:
  host: customer1.example
  gateway: true
```

```yaml
# Tenant 'bob' under tenant-root: derived apex, but wants its own
# LB IP and ACME account (DNS pinned to a specific address).
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: bob
  namespace: tenant-root
spec:
  gateway: true
```

将 `tenant.spec.host` 设置为自定义值仅限集群管理员及 Cozystack/Flux 服务账号操作（运行时由 `cozystack-tenant-host-policy` 强制执行，见[安全模型](#security)）。

#### 选择 GatewayClass

拥有 Gateway 的租户可以指定其运行的类：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
metadata:
  name: acme
  namespace: tenant-root
spec:
  gateway: true
  gatewayClass: edge-tunnel
```

此处的 `edge-tunnel` 仅作占位示例，代表由控制器在集群外部终止 TLS 并将明文转发至 Gateway 的 GatewayClass。请替换为你自己的边缘终止控制器注册的类名。

该字段仅对拥有 Gateway 的租户生效。继承型租户（`gateway` 未设置或为 `false`）通过拥有 Gateway 的最近祖先租户发布服务，并运行在该祖先的类上，因此自身的 `gatewayClass` 无效。留空或省略 `gatewayClass` 将选择 `gateway.className`。

非空但仅包含空白字符的值会在渲染阶段被拒绝，而不会被视为空值。在平台侧和租户侧比较前都会裁剪类名首尾空白，但绝不忽略大小写——`Cilium` 与 `cilium` 被视为不同类，不会匹配默认值。

租户允许指定的集合是 `gateway.tenantSelectableClasses` 加上当前 `gateway.className`，因此租户始终可以显式指定默认类。超出该集合的值会导致该租户自身的 gateway release 在渲染阶段失败（报错会指明类名和允许集合），不会波及其他租户。设置此允许列表的原因在于 Tenant 是租户可写对象，而 `GatewayClass` 是集群级对象：缺少该约束时，租户可将自己的 Gateway 挂载到集群中注册的任何类上，包括管理员仅供内部流量使用的类。

由于允许集合基于*当前*默认值构建，若在仍有租户显式指定旧默认类名时修改 `gateway.className`，该租户的 gateway release 将开始渲染失败。请先将旧类名加入 `gateway.tenantSelectableClasses` 再修改默认值，或先迁移对应租户。在仍有租户引用某类时将其从 `tenantSelectableClasses` 移除，同样只会影响该租户。

发布租户（即 `publishing.ingressName` 指定的命名空间，默认为 `tenant-root`）属于特殊情况：如果它选择的类与 `gateway.className` 的 TLS 终止方式不一致，双向均会在渲染阶段被拒绝。集群级 ACME `ClusterIssuer` 将 HTTP-01 solver 指向发布租户的 Gateway，而该 solver 是否固定绑定 `http` 监听器仅取决于 `gateway.className`，租户自身的选择不会通过该通道传递。如果发布租户自行切换到边缘终止类，solver 将一直绑定在其 Gateway 已不再渲染的监听器上，导致集群内所有 HTTP-01 证书停止签发，且任何状态字段中都不会明示原因。请改用修改 `gateway.className`。

### 继承机制

`apps/tenant` chart 会为每个租户命名空间写入 `namespace.cozystack.io/gateway: <owner-namespace>` 标签：当 `gatewayEffective` 解析为 `true` 时写入本租户命名空间名，继承时写入祖先命名空间名。同一值也会写入租户 `cozystack-values` Secret 中的 `_namespace.gateway`，从而使内置应用（harbor、bucket 等）在渲染 HTTPRoute 时将 `parentRefs.namespace` 指向拥有者命名空间。

要查看某个租户命名空间当前通过哪个 Gateway 继承：

```bash
kubectl get namespace <tenant-ns> \
  -o jsonpath='{.metadata.labels.namespace\.cozystack\.io/gateway}{"\n"}'
```

若值为空，说明继承链中没有任何祖先设置了 `tenant.spec.gateway: true`，该命名空间内的路由不会挂载到任何 Gateway。

拥有者 Gateway 的监听器 `allowedRoutes.namespaces.selector` 精确匹配此标签，因此同一个选择器即可放行拥有者租户树中所有命名空间的路由——包括所有后代租户以及 `attachedNamespaces` 中的 `cozy-*` 命名空间。无需为每个子租户单独创建 ReferenceGrant：标签选择器本身即承担跨命名空间门禁。

在 DNS-01 模式下，控制器会为每个继承子租户向拥有者 Gateway 的通配符 `Certificate` 扩展 `<child-apex>` 和 `*.<child-apex>` SAN（通过列出带有相同 `namespace.cozystack.io/gateway` 值的命名空间并读取各自的 `namespace.cozystack.io/host` 发现），并为每个子顶级域名添加一个 `*.<child-apex>` HTTPS 监听器。若不做此扩展，父租户的单层通配符无法匹配子路由主机名（`harbor.alice.example.org` 比父租户的 `*.example.org` 多出两级标签）。

ACME DNS-01 验证必须对每个 SAN 均成功，这意味着配置的 DNS 提供商账号必须有权限在父租户所服务的每一级顶级域下写入 TXT 记录。对于深层嵌套的继承子租户，需要配置区域委派或使用具有跨顶级域权限的提供商凭据。HTTP-01 模式不受此限制——每个逐监听器验证仅针对具体主机名执行。

选择拥有独立 Gateway 的租户会形成独立边界：拥有专属 `Gateway`，在 ACME 模式下拥有专属 `Issuer`、ACME 账号和 `Certificate`，以及属于自己的继承后代集合。其下的子租户不会与祖父租户共享 HTTP-01 验证状态。

## 证书模式：HTTP-01（默认）vs DNS-01（按需启用）vs 已有 Secret vs edge

`publishing.certificates.solver` 控制单租户 Issuer 获取 TLS 证书的方式——但仅作用于两种 ACME 路径。设置 `publishing.certificates.wildcardSecretName` 会启用第三种模式 `existingSecret`，此时租户直接使用运维人员提供的通配符 Secret，控制器不创建任何 Issuer，同时忽略 solver、DNS-01 提供商和签发者设置。第四种模式 `edge` 由租户的 GatewayClass 决定，而非任何证书配置项。详见下文[证书](#certificates)，以及[平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/)中完整的 `publishing.certificates.dns01.*` 提供商配置键。

`TenantGateway.spec.certMode` 为派生字段，绝不由租户直接填写。gateway chart 按如下顺序解析，首个命中项生效：

| 条件 | `certMode` | 控制器签发的内容 |
| --- | --- | --- |
| 解析出的类位于 `gateway.edgeTerminatedClasses` 中 | `edge` | 不签发任何资源 |
| 设置了 `publishing.certificates.wildcardSecretName` | `existingSecret` | 不签发任何资源；直接引用运维人员的 Secret |
| `publishing.certificates.solver: dns01` | `dns01` | 每个租户签发一个通配符 `Certificate` |
| 其他情况 | `http01` | 每个发布的主机名签发一个 `Certificate` |

因此 `edge` 优先于运维人员提供的通配符 Secret，后者又优先于 solver。在 `edge` 模式下完全不会读取 solver、DNS-01 提供商和签发者名称输入，因此其中存在不受支持的值也不会导致租户 release 失败。`existingSecret` 同样跳过这些校验；只有 `http01` 和 `dns01` 会拒绝无效的 solver、提供商或签发者名称。

### HTTP-01（默认）

开箱即用，无需额外配置。控制器会执行以下操作：

- 在租户命名空间中渲染一个 ACME `Issuer`，其 `http01.gatewayHTTPRoute` solver 指向该租户自身的 Gateway / `http` 监听器。
- 监听挂载到该 Gateway（`parentRefs` 指向它）的 HTTPRoute / TLSRoute。对于 `HTTPRoute` 声明的每个唯一主机名，添加一个逐应用 HTTPS 监听器和一个逐应用 `Certificate`（`dnsNames` 仅包含该主机名），归赢得该主机名的路由所有。由 TLS 透传监听器承接的主机名（无论是否已挂载 `TLSRoute`）以及仅由 `TLSRoute` 声明的主机名，两者都不会生成。
- 逐应用监听器命名规则：`https-<first-label>-<8-hex>`（例如 `https-harbor-deadbeef`）。
- 逐应用证书命名规则：`<tgw>-<first-label>-<8-hex>-tls`。

添加租户自有应用（无论位于拥有者租户还是任意继承子租户下）只需部署其 HTTPRoute，无需修改平台 Package。平台管理的 `cozy-*` 服务（dashboard、keycloak、grafana、alerta、cozystack-api、vm-exportproxy、cdi-uploadproxy）仍与 Ingress 流程一样受 `publishing.exposedServices` 控制——只有列入该列表的服务才会在 `gateway.enabled=true` 时渲染其 HTTPRoute / TLSRoute。

### DNS-01（按需启用）

设置 `publishing.certificates.solver: dns01` 并选择 DNS 提供商：

| `publishing.certificates.dns01.provider` | chart 预校验项 | 运维人员必须提供 |
| --- | --- | --- |
| `cloudflare`（默认） | （无——chart 不会在渲染期报错） | 名称由 `cloudflare.secretName` 指定（默认 `cloudflare-api-token-secret`）的 Secret，其中以 `cloudflare.secretKey`（默认 `api-token`）为键存放 Cloudflare API 令牌 |
| `route53` | `route53.region`（为空时 chart 渲染失败） | IRSA / 实例配置文件，或由 `route53.secretName` 指向的 Secret（其中以 `route53.secretKey`（默认 `secret-access-key`）存放 IAM Secret Access Key）；可选 `route53.accessKeyID` |
| `digitalocean` | （无） | 名称由 `digitalocean.secretName` 指定（默认 `digitalocean-api-token-secret`）的 Secret，其中以 `digitalocean.secretKey`（默认 `access-token`）为键存放 DigitalOcean API 令牌 |
| `rfc2136` | `rfc2136.nameserver`（为空时 chart 渲染失败） | `rfc2136.tsigKeyName` 和 `rfc2136.secretName`；该 Secret 以 `rfc2136.secretKey`（默认 `tsig-secret-key`）存放 TSIG 密钥材料；`rfc2136.tsigAlgorithm` 默认为 `HMACSHA256` |

chart 仅在渲染期对第二列中的键调用 `fail()`；其余项由 cert-manager 在验证时检查，这意味着配置错误会表现为 `Challenge` 停留在 `Pending`，而非 chart 渲染报错。

DNS-01 模式渲染单张覆盖 `<owner apex>` 和 `*.<owner apex>` 的通配符 `Certificate`，以及对应的 `https`（`*.<owner apex>`）和 `https-apex`（`<owner apex>`）监听器。在该顶级域下新发布的应用可直接复用现有通配符证书，无需逐监听器签发。对于每个继承子租户，控制器会将 `<child-apex>` 和 `*.<child-apex>` SAN 扩展进通配符证书的 `dnsNames`，并添加一个 `*.<child-apex>` 监听器。

平台 chart 会将提供商配置写入 `_cluster.dns01-*` 键，供单租户 gateway chart（渲染 TenantGateway CR）以及传统 Ingress 流程使用的集群级 `letsencrypt-prod` / `letsencrypt-stage` ClusterIssuer 共同消费，确保两条路径使用同一个提供商配置。

当你明确需要通配符证书时——例如单个顶级域下运行大量应用的长期集群、多层继承树或 Let's Encrypt 速率限制紧张——请选择 DNS-01。Gateway API 将 `Gateway.spec.listeners` 上限限定为 64，而 HTTP-01 消耗配额最快：每个发布的主机名占 1 个 HTTPS 监听器，加上必选的 `http` 监听器，再加上每个 TLS 透传服务和每个 `tlsPassthroughListeners` 条目各占 1 个透传监听器。透传主机名只占 1 个而非 2 个名额：它由透传监听器保留，不另生成 HTTPS 监听器。在带有三个默认透传服务的发布租户上，总数为 `1 + N + 3`，因此单租户在 HTTP-01 下接近 60 个发布应用时就会触达上限。控制器在写入 `Gateway` 前会统计组装后的监听器总数，超过 64 时在 `TenantGateway` 上报告 `Ready=False` 并在消息中说明配额超限。DNS-01 则可将顶级域下的所有主机名收敛到极少数固定监听器中。

### existingSecret（运维人员提供的通配符证书）

设置 [`publishing.certificates.wildcardSecretName`](/docs/v1.7/operations/configuration/platform-package/) 后，租户将完全退出 ACME：`TenantGateway` 的监听器直接指向该已有 Secret，控制器既不签发 `Issuer` 也不签发 `Certificate`。此路径下会忽略 solver、DNS-01 提供商和签发者配置。监听器形态与 DNS-01 一致，因此同样不会触及 64 监听器上限。

当证书在集群外部签发时——例如企业 CA、已有通配符证书，或前置终止型 LB 已持有证书——适合选用此模式。启用前请先阅读[证书](#certificates)：该 Secret 名称会传递给所有租户，且在默认 Ingress 路径下，拥有独立 Ingress 控制器的子租户会退化为提供自签名证书（[cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)）。

### edge（由类提供方终止 TLS）

此模式不由任何证书配置项触发。当租户 Gateway 解析出的类位于 `gateway.edgeTerminatedClasses` 中时，租户即进入该模式——类提供方在上游终止 TLS 并将明文流量转发至 Gateway，因此 Gateway 无需提供证书，cert-manager 也无需签发任何资源。

Gateway 上的变化如下：

- **仅监听 80 端口。** 监听器为用于 `*.<apex>` 的 `edge`、用于 `<apex>` 的 `edge-apex`，以及为每个继承子租户创建、承载 `*.<child-apex>` 的 `edge-child-<first-label>-<8-hex>`。不创建 443 端口监听器，也不创建无主机名的 80 端口监听器。
- **不创建单租户 ACME `Issuer` 和 `Certificate`。**
- **不创建 HTTP→HTTPS 重定向 `HTTPRoute`。** 重定向预期由边缘层完成。
- **不创建 TLS 透传监听器。** 不会向 `TenantGateway` 写入 `tlsPassthroughServices`，因此租户 Kubernetes API、虚拟机导出和 CDI 上传端点不会通过此类 Gateway 发布。拥有这些端点的包仍会创建其 `TLSRoute` 对象，但它们匹配不到任何监听器。
- **edge 监听器的 `allowedRoutes.kinds` 仅为 `HTTPRoute`**——比其他模式下 443 端口监听器携带的 `HTTPRoute` + `TLSRoute` 更窄，原因相同：透传路由无处挂载。
- **应用 `HTTPRoute` 按主机名挂载的行为与其他模式完全一致。** edge 监听器携带与其余模式下 HTTPS 监听器相同的命名空间选择器，因此[继承机制](#inheritance)保持不变。

{{% alert title="重要" color="warning" %}}

将某个类列入 `gateway.edgeTerminatedClasses` 是对该类行为的声明，平台不会对其加以校验。如果列表中某个类的提供方实际*并未*终止 TLS，其 Gateway 将在公网地址上以纯 HTTP 提供所有应用主机名，既无重定向也无证书。

{{% /alert %}}

移除透传监听器的影响范围值得单独强调，且仅在相关端点通过 Gateway 发布时发生：各端点仅在 `gateway.enabled` 开启且其名称仍在 `publishing.exposedServices` 中时才会渲染 `TLSRoute`，因此在默认的 `gateway.enabled: false` 下并不存在此类路由，也就没有损失。当两个条件同时满足时，若将 `gateway.className` 设为边缘终止类，发布租户也会进入 edge 模式，从而导致平台自身端点停止对外发布——Kubernetes API 的 `TLSRoute` 绑定在 `tls-api` 监听器上，而 edge Gateway 没有该监听器，于是租户 Kubernetes API 停止服务，虚拟机导出和 CDI 上传也会随之失效。渲染阶段不会报错，本侧也不会报告异常：在 edge 模式下，控制器既不写入也不清除任何路由状态条件，因此切换后成为孤儿的 `TLSRoute` 可能会继续显示控制器在先前模式下写入的 `Accepted=True`。此类路由是否带有状态条件完全取决于类控制器。仅将子租户放到边缘类上可避免此问题，因为平台自身路由仍指向发布租户的 Gateway。

#### 在不同类之间迁移租户

迁入边缘终止类后，在下一次调谐时发生如下变化：

| 对象 | 处理方式 |
| --- | --- |
| 单租户 ACME `Issuer` | 删除 |
| 逐监听器与通配符 `Certificate` 对象 | 删除 |
| 由这些 `Certificate` 签发的 TLS Secret | 保留在命名空间中，不再被引用 |
| HTTP→HTTPS 重定向 `HTTPRoute` | 删除 |
| `publishing.certificates.wildcardSecretName` 的副本 | 从该租户命名空间中删除 |
| 控制器先前写入的路由状态条件 | 保持原样 |

所有删除操作均受所有权保护：并非由本控制器创建的同名对象会被原样保留。TLS Secret 之所以留存，是因为 cert-manager 以其上游 chart 默认值 `enableCertificateOwnerRef: false` 运行（Cozystack 未改写该值），因此 `Certificate` 并不拥有它签发出的 Secret。所有模式切换均遵循此行为，并非 edge 模式引入。清理遗留 Secret 需由运维人员手动执行。

通配符副本被回收是因为该命名空间不再作为 TLS 终止点，但以下三种情况仍会保留该副本：命名空间同时拥有一个 Ingress 控制器（仍需本地终止 TLS）；命名空间中只要有*任意一个* `TenantGateway` 位于非 edge 类上就会保留副本（有一个即足够，而非按数量判定）；当命名空间中的 `TenantGateway` 对象无法列举，或命名空间带有 Gateway 拥有者标签但尚未创建 `TenantGateway` 时也会保留，以防瞬时读取失败误删 Gateway 可能仍在使用的密钥。

迁出边缘终止类后，系统会按新模式的要求恢复对应资源：在 `http01` 或 `dns01` 模式下恢复 ACME `Issuer` 和 `Certificate`，在任意非 edge 模式下恢复重定向路由，并在设置了 `publishing.certificates.wildcardSecretName` 时恢复通配符副本。

迁移的两部分之间没有先后顺序保证。两者由同一次写入触发（HelmRelease 将新的 `certMode` 写入 `TenantGateway`），但由两个运行在独立工作队列上的控制器执行：通配符 Secret 控制器监听 `TenantGateway` 并清理副本，而 tenant-gateway 控制器重新渲染 `Gateway`，随后类控制器再重新编程数据平面。由于清理与重编程之间没有顺序同步，从 `existingSecret` **迁入 edge 类**的租户可能会在短暂窗口内继续通过 HTTPS 监听器提供服务，而其 Secret 已被移除。从 `existingSecret` 迁往 `http01` 或 `dns01` 不存在该窗口：命名空间仍承担 TLS 终止，因此副本不会被清理。

## 逐服务路由

当 `gateway.enabled=true` 时，以下服务会从 `Ingress` 切换为 Gateway API 资源。**渲染门禁**列区分了平台开关开启即始终渲染路由的服务，以及额外要求列入 `publishing.exposedServices` 的服务（还有依赖 `_namespace.gateway` 已填充的单租户应用）。

### HTTPRoute（在 Gateway 上终止 TLS）

| 服务 | 命名空间 | `HTTPRoute` 名称 | 后端 | 监听器 | 渲染门禁 |
| --- | --- | --- | --- | --- | --- |
| dashboard | `cozy-dashboard` | `dashboard` | `incloud-web-gatekeeper:8000` | 逐应用 `https-dashboard-...`（HTTP-01）或 `https`（DNS-01） | `gateway.enabled` 且 `dashboard` 在 `publishing.exposedServices` 中 |
| keycloak | `cozy-keycloak` | `keycloak` | `keycloak-http:80` | 同上 | `gateway.enabled` |
| grafana | `cozy-monitoring` | `grafana` | `grafana-service:3000` | 同上 | `gateway.enabled` |
| alerta | `cozy-monitoring` | `alerta` | `alerta:80` | 同上 | `gateway.enabled` |
| harbor | 租户命名空间 | `<release-name>` | `<release-name>:80` | 拥有者租户的 Gateway | 已设置 `_namespace.gateway`（任意祖先已启用） |
| bucket | 租户命名空间 | `<bucket-name>-ui` | `<bucket-name>-ui:8080` | 拥有者租户的 Gateway | 已设置 `_namespace.gateway` |

cert-manager 的 HTTP-01 solver 会在同一 Gateway 的 `http` 监听器上创建临时 `HTTPRoute`，路径匹配 `/.well-known/acme-challenge/`——是否固定绑定该监听器仅取决于 `gateway.className`，因此当平台默认类为边缘终止类时会去掉该绑定。更精确的路径匹配会优先于兜底的 HTTP→HTTPS 重定向 HTTPRoute。

### TLSRoute（TLS 透传）

需要基于 SNI 进行透传的服务（客户端出示证书，后端自行终止 TLS）会在专用 Passthrough 监听器上使用 `TLSRoute`。每个服务对应一个监听器，主机名限定为该服务的 FQDN：

| 服务 | 命名空间 | `TLSRoute` 名称 | 后端 | 监听器 | 渲染门禁 |
| --- | --- | --- | --- | --- | --- |
| Kubernetes API | `default` | `kubernetes-api` | `kubernetes:443` | `tls-api` | `gateway.enabled` 且 `api` 在 `publishing.exposedServices` 中 |
| KubeVirt 虚拟机导出 | `cozy-kubevirt` | `vm-exportproxy` | `vm-exportproxy:443` | `tls-vm-exportproxy` | `gateway.enabled` 且 `vm-exportproxy` 在 `publishing.exposedServices` 中 |
| KubeVirt CDI 上传 | `cozy-kubevirt-cdi` | `cdi-uploadproxy` | `cdi-uploadproxy:443` | `tls-cdi-uploadproxy` | `gateway.enabled` 且 `cdi-uploadproxy` 在 `publishing.exposedServices` 中 |

控制器会为 gateway chart 的 `tlsPassthroughServices` 值（默认 `[api, vm-exportproxy, cdi-uploadproxy]`）中的每一项实例化一个 Passthrough 监听器；chart 仅在平台自身 `TLSRoute` 挂载的位置写入该值：即在 `gateway.enabled` 开启时，于发布租户（`publishing.ingressName` 指定的命名空间，默认 `tenant-root`）上且仅针对 `publishing.exposedServices` 列出的名称写入。其他租户的 Gateway 均不携带这些监听器，从 `publishing.exposedServices` 移除某服务会同时移除其监听器与 `TLSRoute`。在 [edge](#edge-tls-terminated-by-the-class-provider) 模式下完全不写入该值，三个监听器均不存在。

在 HTTP-01 模式下，由透传监听器承接的主机名仅凭 `TenantGateway` 规约即被保留给该监听器：无论是否已挂载 `TLSRoute`、也无论该路由指向何处，都不会在 443 端口为其渲染 HTTPS 监听器或证书。若某个 `HTTPRoute` 声明的所有主机名均被如此保留，其状态会显示 `Accepted=False` 且原因为 `NoMatchingListenerHostname`；若该路由还声明了其他未被占用的主机名，则仍保持 `Accepted` 并在该主机名上正常提供服务。对于 `api.<apex>` 而言，这意味着客户端始终连接到管理集群 kube-apiserver 自身的服务证书，因此该证书的 SAN 中必须包含 `api.<apex>`。

`TLSRoute` 来自 Gateway API experimental 通道，也就是 Cozystack 内置打包的 CRD 集合。该集合同时提供 `v1`（存储版本）以及仍被提供但已标记弃用的 `v1alpha2` 和 `v1alpha3`。平台自身的 TLSRoute 模板（`cozystack-api`、`kubevirt`、`kubevirt-cdi`）目前写入的是 `v1alpha2`，因此将其迁移至 `v1` 属于 Cozystack 侧的变更，无需等待上游。

### 原生端口上的 TLS 透传

`TenantGateway` 还支持 `spec.tlsPassthroughListeners`，用于配置非 443 端口的四层（L4）TLS 透传监听器列表。每个条目都会在其指定端口上渲染一个名为 `tls-<name>`、处于 `Passthrough` 模式、匹配单个 SNI 主机名的监听器，与租户的其他监听器并存。该监听器绝不终止 TLS：依据 `ClientHello` 中的 SNI 选择路由并将原始 TLS 流直接转发至后端，使数据库引擎能够在客户端预期的原生端口上出示自己的证书，同时复用租户 Gateway 的地址。它独立于上述 443 端口形态的 `tlsPassthroughServices`，二者互不替代。

目前尚未有 chart 或平台值设置该字段，也没有托管应用自动挂载到此监听器，因此需直接向 `TenantGateway` 写入条目。merge patch 会替换整个列表，因此请包含所有希望保留的条目：

```bash
kubectl -n tenant-root patch tenantgateway cozystack --type=merge \
  -p '{"spec":{"tlsPassthroughListeners":[{"name":"redis","port":6379,"hostname":"redis.example.org"}]}}'
```

每个条目包含三个必填字段：

| 字段 | 规则 |
| --- | --- |
| `name` | 最长 63 个字符的 DNS-1123 标签，在列表内唯一。渲染出的监听器名称为 `tls-<name>`。不得与 `tlsPassthroughServices` 中的条目重复（后者渲染同名监听器）。 |
| `port` | 范围 1 至 65535，与其他所有条目互不相同，且不能为 80 或 443（这两个端口归 Gateway 自有监听器使用）。 |
| `hostname` | 监听器匹配的 SNI，可以是精确主机名或最左标签为通配符的域名（如 `*.db.example.org`）。必须等于租户顶级域或为其子域名。 |

端口范围、端口唯一性、顶级域校验和名称冲突规则通过 CRD 上的 CEL 规则强制执行，因此非法条目在写入时就会被直接拒绝。控制器还会额外校验两条规则，违规时在 `TenantGateway` 上报告 `Ready=False`：任意两个透传监听器不得匹配相同 SNI（计入 443 端口的 `tls-<svc>` 监听器及通配符，因此与内置的 `api.<apex>` 监听器并存时，`*.<apex>` 会被拒绝），且组装后的监听器总数不得超过 Gateway API 的 64 个上限。

声明条目仅创建监听器本身。只有当某个 `TLSRoute` 通过 `sectionName: tls-<name>` 挂载到该监听器并指定后端 `Service` 后，流量才会被转发；同时必须由该后端（而非 Gateway）出示匹配该监听器主机名的证书：

```yaml
apiVersion: gateway.networking.k8s.io/v1alpha2
kind: TLSRoute
metadata:
  name: redis
  namespace: tenant-root
spec:
  parentRefs:
    - name: cozystack
      sectionName: tls-redis
  hostnames:
    - redis.example.org
  rules:
    - backendRefs:
        - name: <backend-service>
          port: 6379
```

只有来自 Gateway 拥有者租户命名空间的路由可以挂载。这类监听器按 `kubernetes.io/metadata.name` 标签（而非 `namespace.cozystack.io/gateway`）筛选，因此继承子租户与 `attachedNamespaces` 中的命名空间都无法接入数据库端口。在 HTTP-01 模式下，一旦声明条目，该主机名即被保留：无论是否挂载路由，都不会在 443 端口为其渲染 HTTPS 监听器或证书。

数据库引擎必须以 TLS 握手开启连接。由服务端先以明文发言的协议（例如 3306 端口上的 MySQL 和 MariaDB）不会发送监听器等待的 `ClientHello`，因此无法通过此方式发布。5432 端口上的 PostgreSQL 仅在服务端与客户端均直接协商 TLS 时可用。

当前限制：

- 当租户处于 `edge` 证书模式时该字段会被拒绝；已存储的条目也会阻止该租户后续切换至 `edge`（其 gateway release 会持续渲染失败直至移除该字段）。`http01`、`dns01` 和 `existingSecret` 模式均支持该字段。
- 每个条目必须使用独立端口，因此同一引擎的两个实例无法共享其原生端口并仅靠 SNI 区分。
- 声明的端口并非访问边界。取决于 Gateway 的其他配置，Cilium 可能会通过单个仅按 SNI 匹配的代理监听器承接 Gateway 的所有端口，因此携带该主机名的 `ClientHello` 可能经由负载均衡器转发的其他端口到达后端。请将该主机名视为公开可达，并为后端配置自身的身份认证。
- gateway release 既不会回滚也不会删除手工添加的条目，因此已发布的端口会一直保持发布状态，直到人工删除该条目。请妥善记录手工添加的配置。

## 安全模型

Cozystack 中的租户完全通过 `cozystack-api` 提供的 `apps.cozystack.io/*` 资源（Tenant、Bucket、Kubernetes 等）与平台交互。租户 RBAC（`cozy:tenant:*` 聚合到租户自身命名空间的 RoleBinding 中）不授予对 `gateway.networking.k8s.io/*`、核心 `Namespaces` 或 `cozystack.io/Package` 的写权限。下文防护机制按防护对象分为两组——五层防护中的大多数并非针对租户用户输入（租户原本就没有相应 RBAC 权限），而是用于防范 cozystack-controller / Flux 的缺陷、应用 chart 的供应链攻击以及集群管理员的混淆代理人失误。所有准入期检查在**策略评估出错时均采用默认拒绝（fail-closed）**（`failurePolicy: Fail`、`validationActions: [Deny]`）——无法求值的策略一律拒绝而非放行。这与命名空间主机标签缺失时各 CEL 表达式的行为属于不同维度，各层在此点上有所不同：第 5 层拒绝，第 2 层放行，具体行为见各层说明。

**Tenant 用户输入门禁**——第 3 层（`cozystack-tenant-host-policy`）。`Tenant.spec.host` 是用户可传入且直接构成主机名层安全边界的字段；它在每次 Create / Update 时都会经过 `cozystack-api` 的准入链校验。

`Tenant.spec.gatewayClass` 是另一个背后存在安全边界的租户可写字段，但其门禁机制不同——在审计租户可写接口时值得了解，因为它并未出现在下述五层之中。租户只能指定当前的 `gateway.className` 或运维人员在 `gateway.tenantSelectableClasses` 中列出的类，该允许列表在**渲染期**于租户自身的 gateway release 中强制执行，而非通过 `ValidatingAdmissionPolicy`。因此它不属于上述默认拒绝的准入框架：非法值只会令该租户自身的 release 渲染失败（错误信息会指明类名和允许集合），不会影响其他租户。详见[选择 GatewayClass](#picking-a-gatewayclass)。

**纵深防御**——第 1、2、4、5 层。当前威胁模型面向 chart 缺陷、控制器缺陷、应用 chart 供应链攻击以及集群管理员的混淆代理人失误；租户本身不具备直接写入 Gateway 或 HTTPRoute 的 RBAC 权限。如果未来该 RBAC 范围扩大（例如新增 RoleBinding、包含 `gateway.networking.k8s.io/*` 的 CRD 聚合角色，或某个应用 chart 授予其自身 ServiceAccount 路由写权限），这些层仍会对新的调用方强制实施相同的主机名约束——它们并非被租户输入绕过，只是目前尚未被租户直接触及。

`gateway.attachedNamespaces` 中刻意允许填入 `tenant-*` 条目：跨租户劫持的防线是监听器标签选择器（由第 1、2、4、5 层封堵），而非静态附加列表，因此列表中的 `tenant-*` 命名空间只是与 `cozy-*` 条目一样获得网关附加标签。

```mermaid
flowchart TD
    USER["Tenant user<br/>(apps.cozystack.io/* via cozystack-api)"]
    CHART["App chart bug /<br/>supply-chain compromise"]

    L3["L3 VAP: Tenant spec.host writes<br/>restricted to trusted callers"]
    RT["Render-time allowlist:<br/>gatewayClass must be className<br/>or in tenantSelectableClasses"]

    L1["L1: Listener allowedRoutes selector<br/>(HTTPS: namespace.cozystack.io/gateway;<br/>HTTP-80: kubernetes.io/metadata.name;<br/>edge mode: no HTTP-80 whitelist)"]
    L2["L2 VAP: Gateway listener hostname<br/>matches namespace.cozystack.io/host"]
    L4["L4 VAP: namespace.cozystack.io/host label<br/>writes restricted to trusted callers"]
    L5["L5 VAP: HTTPRoute/TLSRoute/GRPCRoute<br/>hostnames required, match namespace label<br/>(tenant-* only)"]

    GW["Cross-tenant hostname hijack<br/>BLOCKED"]

    USER -->|Tenant spec.host| L3
    USER -->|Tenant spec.gatewayClass| RT
    L3 --> GW
    RT --> GW

    CHART -->|emits Gateway/HTTPRoute| L1
    CHART --> L2
    CHART --> L4
    CHART --> L5
    L1 --> GW
    L2 --> GW
    L4 --> GW
    L5 --> GW
```

### 第 1 层——监听器 `allowedRoutes` 命名空间选择器

租户 Gateway 上的每个监听器均固定设置 `allowedRoutes.namespaces.from: Selector`。具体选择逻辑因监听器角色而异：

- **HTTPS 和 TLS 透传监听器**使用 `matchLabels: { namespace.cozystack.io/gateway: <owner-namespace> }`。在 [edge](#edge-tls-terminated-by-the-class-provider) 模式下不存在这两类监听器，取而代之的 80 端口 `edge*` 监听器携带相同的宽范围选择器。该标签值为 TenantGateway 所在的命名空间——对 `tenant-root` 而言是 `tenant-root`，对 `tenant-alice` 而言是 `tenant-alice`（即完整命名空间名，而非裸租户名）。该标签由 `apps/tenant` chart 写入每个租户命名空间（拥有 Gateway 时为自身命名空间名，否则为继承祖先的命名空间名），并由控制器打到 `attachedNamespaces` 中的每个命名空间上。没有匹配标签值的命名空间无法向这些监听器挂载任何 HTTPRoute / TLSRoute。
- **纯 HTTP 监听器（80 端口）** 在内置 `kubernetes.io/metadata.name` 标签上使用更严格的 `matchExpressions` 白名单——仅允许拥有者租户自身命名空间（控制器拥有的重定向 HTTPRoute 所在处）以及 `cozy-cert-manager`（HTTP-01 ACME 验证 HTTPRoute 所在处）。因此，按主机名挂载的应用 HTTPRoute 无法绑定到 80 端口静默提供明文服务。**本层在 [`edge` 证书模式](#edge-tls-terminated-by-the-class-provider)下不生效**，因为该模式完全不渲染无主机名的 80 端口监听器，且其渲染的 80 端口监听器带有与其他模式下 HTTPS 监听器相同的宽范围 `namespace.cozystack.io/gateway` 选择器。在 edge 模式下，应用路由按设计绑定 80 端口并以明文提供服务，因为 TLS 已在类提供方的边缘层终止——详见[本机制不防御的风险](#what-this-does-not-defend)。

443 端口监听器将 `allowedRoutes.kinds` 限定为 `HTTPRoute` 和 `TLSRoute`（在每个监听器上同时列出两者，以便 Cilium 将监听器区分开），因此 `GRPCRoute`、`TCPRoute` 和 `UDPRoute` 无法挂载到 443 端口。80 端口监听器不设置 kinds，对于 HTTP 监听器而言这意味着同时允许 `GRPCRoute`，第 5 层也因此将 `GRPCRoute` 纳入覆盖范围。

### 第 2 层——`cozystack-gateway-hostname-policy`

作用于 `gateway.networking.k8s.io` `Gateway` `v1` 和 `v1beta1` 版本 CREATE/UPDATE 操作的 `ValidatingAdmissionPolicy`（从而兼顾仍在提供 `v1beta1` Gateway 的集群）。CEL 表达式读取 `namespaceObject.metadata.labels["namespace.cozystack.io/host"]`，并拒绝任何主机名不等于该值且非其子域名的监听器。`matchConditions` 将该 VAP 限定为仅作用于 `tenant-*` 命名空间，不会影响无关命名空间（例如 `kube-system`）中的 Gateway。

由于该 VAP 读取的是命名空间标签（而非集群级 ConfigMap），拥有完全独立顶级域名的租户（例如 `customer1.example`，并非平台顶级域的子域名）也能正确通过校验——VAP 并不假定存在子域名层级。

**本层采用默认放行（fail-open），而第 5 层采用默认拒绝（fail-closed），这种差异是刻意设计的。** 当主机标签为空时，本层 CEL 会短路放行，因此对于缺少 `namespace.cozystack.io/host` 的 `tenant-*` 命名空间保持宽松；同一表达式也放行完全未声明主机名的监听器。相反，第 5 层会拒绝缺少该标签的命名空间中的路由。正常运行状态下，平台会在创建租户时设置该标签，并由第 4 层保证其不可变，从而在实践中闭合该缺口——但 Gateway 侧的保障是有条件的（依赖标签存在），而非无条件的。平台的[威胁模型](https://github.com/cozystack/cozystack/blob/main/docs/security/threat-model.md)定义了这一安全姿态及其补偿控制与边界；若两处文档存在任何出入，请以威胁模型文档为准。

### 第 3 层——`cozystack-tenant-host-policy`

作用于 `apps.cozystack.io/v1alpha1 Tenant` CREATE/UPDATE 操作的 `ValidatingAdmissionPolicy`。除非调用方属于 `system:masters` 组，或为 `system:serviceaccounts:cozy-system`、`system:serviceaccounts:cozy-cert-manager`、`system:serviceaccounts:cozy-fluxcd`、`system:serviceaccounts:kube-system` 之一，否则拒绝设置或修改 `spec.host`。租户仍可创建 `spec.host` 为空的子租户（常规继承流程）。

这堵住了租户用户通过创建 `spec.host=dashboard.example.org` 的 Tenant 来诱使租户 chart 向其命名空间写入劫持标签的攻击路径。

`cozystack-api` 是自定义实现的聚合 APIServer。Tenant CR 在 `pkg/registry/apps/application/rest.go` 中的 REST 处理器显式调用了 Create / Update / Delete 中的 `createValidation` / `updateValidation` / `deleteValidation` 回调——不同于 `genericregistry.Store`，自定义 REST 处理器必须自行接入这些钩子。接入后，所有作用于 `apps.cozystack.io/*` 的 ValidatingAdmissionPolicy 和 ValidatingWebhook 均会按 apiserver 契约在全部三种操作上触发。

### 第 4 层——`cozystack-namespace-host-label-policy`

作用于核心 `v1 Namespace` CREATE/UPDATE 操作的 `ValidatingAdmissionPolicy`。它将 `namespace.cozystack.io/host` 视为实质上不可变：除非调用方位于与第 3 层相同的可信调用方白名单中，否则拒绝任何值**变更**（包括从空变为非空的首次写入，涵盖 CREATE 和 UPDATE）。任意调用方均可幂等地重复应用**相同**的值——CEL 实际的报错信息（“namespace label namespace.cozystack.io/host is immutable once set”）即体现了这一点。只有 Cozystack/Flux 服务账号（负责应用租户 chart）可以设定或修改该标签值。

结合第 3 层后，租户用户既无法通过 Tenant CR 也无法通过命名空间标签来设定或篡改自己的主机域名。

### 第 5 层——`cozystack-route-hostname-policy`（HTTPRoute）、`cozystack-route-hostname-policy-tls`（TLSRoute）与 `cozystack-route-hostname-policy-grpc`（GRPCRoute）

三个共享同一套 CEL 表达式的 `ValidatingAdmissionPolicy` 对象：`cozystack-route-hostname-policy` 针对 `gateway.networking.k8s.io` `HTTPRoute` CREATE/UPDATE，`cozystack-route-hostname-policy-tls` 针对 `TLSRoute`，`cozystack-route-hostname-policy-grpc` 针对 `GRPCRoute`。每条规则均列出内置 CRD 集合所提供的全部版本：`HTTPRoute` 覆盖 `v1` 和 `v1beta1`，`TLSRoute` 覆盖 `v1`、`v1alpha2` 和 `v1alpha3`，`GRPCRoute` 覆盖 `v1`。之所以覆盖 `GRPCRoute`，是因为 80 端口监听器未设置 `allowedRoutes.kinds`，而对 HTTP 监听器而言未设置列表会同时放行携带自身 `spec.hostnames` 的 `GRPCRoute`。三者均作用于 `tenant-*` 命名空间（`cozy-*` 由集群管理员管理，受信任并可在任意顶级域下发布）。路由必须声明非空的 `spec.hostnames`，且每个条目都必须等于该命名空间的 `namespace.cozystack.io/host` 标签或其子域名。省略 `spec.hostnames` 或将其设为空列表的路由会被拒绝：在 Gateway API 规范中，此类路由并非“不匹配任何域名”，而是会继承所挂载全部监听器的主机名，而准入策略无法解析父级 Gateway 来校验这些主机名。**标签缺失时默认拒绝：** 缺少 `namespace.cozystack.io/host` 的 `tenant-*` 命名空间会被拒绝，而非静默放行。运维人员执行 `kubectl get validatingadmissionpolicy` 时可以看到全部三个对象。

本层作为纵深防御，防范因应用 chart 缺陷或供应链攻击而在租户顶级域之外生成 Gateway API 资源——按设计，Cozystack 中的租户不持有 `gateway.networking.k8s.io/*` RBAC，因此它并非针对租户用户的防线。同顶级域内的跨命名空间冲突（例如租户 chart 声称占用某个 `cozy-*` 应用的主机名）由控制器在调谐期处理，且**仅限 HTTP-01 模式**——详见下文[HostnameConflict 冲突裁决](#hostnameconflict-resolution)中关于各模式处理方式的说明。

允许的主机后缀始终取自命名空间自身的 `namespace.cozystack.io/host` 标签——第 5 层对 `tenant-root` 不做特殊处理，也没有硬编码的派生规则。无论 `apps/tenant` chart 向该标签写入了什么值（继承子租户派生的 `<name>.<parent apex>`、`tenant-root` 对应的集群 `publishing.host`，或自定义顶级域租户由运维人员设置的 `tenant.spec.host`），该命名空间内所有路由的主机名都必须以此结尾。由于 VAP 读取标签而非假定子域名层级，拥有独立顶级域的租户（如 `customer1.example` 而非子域名）同样能被正确处理。

### HostnameConflict 冲突裁决

当来自不同命名空间的两条路由声明同一主机名时，控制器按确定性规则选出胜出者：

- 来自 `cozy-*` 命名空间（集群管理员管理的平台服务）的路由优先于来自其他任意命名空间的路由。
- 同一优先级内，`<namespace>/<name>` 按字典序较小的路由胜出。

落败路由会在 `Status.Parents` 中收到由本控制器（`gateway.cozystack.io/tenantgateway-controller`）写入的 `Accepted=False` 与 `Reason=HostnameConflict`。其他控制器（如 Cilium）写入的状态条目保持不动。

该机制**仅在 HTTP-01 模式下运行**。对于通过顶级域通配监听器承接所有主机名的三种模式——DNS-01、`existingSecret` 和 [edge](#edge-tls-terminated-by-the-class-provider)——`collectHostnameClaims` 均返回空，因此不收集声明、不裁决胜负，也不写入或移除路由状态。不同命名空间中声明同一主机名的两条路由均会被放行，最终由哪条路由响应取决于类控制器。

### 外部对象接管防护

六条调谐路径拒绝静默改写或接管与控制器派生名称/注解相同但并非由本 `TenantGateway` 创建的既有资源：

- `Gateway`（与 TenantGateway 同名）
- 重定向 `HTTPRoute`（`<tgw>-http-redirect`）
- 单租户 `Issuer`（`<tgw>-gateway`，仅 ACME 证书模式）
- 通配符 `Certificate`（`<tgw>-gateway-tls`，DNS-01 模式）
- 逐监听器 `Certificate`（`<tgw>-<first-label>-<8-hex>-tls`，HTTP-01 模式）
- 命名空间标签 `namespace.cozystack.io/gateway`——控制器仅在带有自身 `cozystack.io/gateway-attached-by` 注解的命名空间上写入或移除此标签。由 `apps/tenant` chart 写入的标签（不带该注解）绝不会被触碰，从而确保租户命名空间的继承关系在每次调谐后完好无损。

对于上述具名对象路径，若运维人员按控制器派生名称手工固定了 Certificate 或 Issuer（例如私有 CA、手工证书固定或内部 ACME），会在 TenantGateway 上收到明确的 `Ready=False/ReconcileError` 状态，而不会导致原有配置被静默覆盖或改由另一个 ACME 账号重新签发。报错消息会指明冲突对象，运维人员可以选择删除它（将所有权移交控制器）或将其重命名。

### 本机制不防御的风险

以下剩余边界属于设计取舍，而非运行时漏洞：

- **集群管理员凭据。** 任何属于 `system:masters` 或持有匹配 Cozystack/Flux SA 的主体都可以设置任意主机名。在该信任级别下，Gateway API 隔离并非最薄弱环节。
- **DNS 控制权。** 如果租户通过 VAP 校验的主机名并未解析到集群 LB IP，则无法完成 ACME HTTP-01 验证，既不会签发 Certificate，即便准入环节放行了 Gateway 也无法实施劫持。ACME 基于 DNS 的身份验证构成了最后一道防线。但在 `existingSecret` 和 `edge` 模式下不存在这层保障——二者均不签发任何证书，也就不会验证域名控制权。在 `existingSecret` 模式下，系统按原样信任运维人员提供的 Secret；在 `edge` 模式下，类提供方要求的校验即路径上的唯一检查。
- **边缘终止类上的明文传输。** 在 [`edge` 证书模式](#edge-tls-terminated-by-the-class-provider)下，Gateway 在所有应用主机名上提供纯 HTTP 服务，且不会渲染其他模式下用于阻止明文的 80 端口白名单。这符合设计意图（TLS 已在类提供方终止），但意味着提供方边缘到 Gateway 这一跳的机密性由类提供方而非本平台保障；若将实际并未终止 TLS 的类列入 `gateway.edgeTerminatedClasses`，所有主机名都会以明文对外发布，平台侧无法拦截。
- **共享 LB 分配器。** 多个拥有 Gateway 的租户从同一个管理员管理的地址池（MetalLB、Cilium LB-IPAM 等）分配 IP 时，会按该分配器的规则竞争地址。每个 Service 的 IP 唯一性由分配器负责，与集群中其他 LoadBalancer Service 相同。

## 证书

在两种 ACME 模式下，每个设置了 `spec.gateway: true` 的租户都会获得自己的 cert-manager `Issuer`（命名空间级，非 `ClusterIssuer`），命名为 `<tgw>-gateway`。该 Issuer 通过 `privateKeySecretRef: <tgw>-acme-account` 持有独立的 ACME 账号。所有 Certificate 均引用 `issuerRef.kind: Issuer, name: <tgw>-gateway`。

在 **HTTP-01 模式**下，每个已发布应用主机名对应一张 Certificate（命名为 `<tgw>-<first-label>-<8-hex>-tls`）。在 **DNS-01 模式**下，单张通配符 Certificate（命名为 `<tgw>-gateway-tls`）覆盖 `<owner apex>` 和 `*.<owner apex>`，并为每个继承子租户扩展子顶级域 SAN（`<child-apex>` 和 `*.<child-apex>`）。

上述两种均属于 ACME 模式。设置 [`publishing.certificates.wildcardSecretName`](/docs/v1.7/operations/configuration/platform-package/) 会启用第三种模式 **existingSecret**：`TenantGateway` 直接引用运维人员提供的 Secret，控制器不再签发单租户 `Issuer` 和 `Certificate`——此路径下会跳过 solver、DNS-01 提供商与签发者设置，并回收先前由其拥有的 `Issuer` 和 `Certificate`。切换模式时**不会**删除 ACME 账号私钥（`<tgw>-acme-account`），仅删除引用它的 `Issuer`；私钥会在租户 gateway release 被移除时由 post-delete 钩子清理，而非在模式切换时删除。集群级 `letsencrypt-prod` / `letsencrypt-stage` `ClusterIssuer` 不受影响：它们仍依据 `publishing.certificates.solver` 渲染，并照常在渲染期校验 DNS-01 提供商配置。监听器形态与 DNS-01 一致：一个 `*.<apex>` 监听器、一个 `<apex>` 监听器，以及每个继承子租户一个 `*.<child-apex>` 监听器，全部指向同一 Secret。

此时子租户的证书覆盖分为三种情形，各自有不同的失效表现和应对方法。前两种适用于 Gateway 路径；第三种适用于默认的 ingress-nginx 路径，目前是一个未修复的缺陷而非可通过配置规避的限制：

- **继承子租户**（默认情况，未设 `spec.gateway`）没有自己的 Gateway。其 `*.<child-apex>` 监听器渲染在拥有者的 Gateway 上，并绑定到*拥有者*命名空间中的 Secret，因此能否覆盖完全取决于该 Secret 的 SAN 列表——单纯的 `*.<apex>` 无法匹配 `*.<child-apex>`，访问子域名的客户端会收到拥有者的证书并报主机名不匹配。将 Secret 复制到子租户命名空间无济于事，因为没有监听器会读取它；SAN 本身必须覆盖每个子顶级域。
- **拥有独立 Gateway 的子租户**（`spec.gateway: true`）会渲染自己的 `TenantGateway`，通过集群 values 通道继承 Secret *名称*，并在**自身**命名空间内解析它。虽然 Gateway API 允许监听器通过 `ReferenceGrant` 引用跨命名空间 Secret，但本控制器不采用该机制：其渲染的 `certificateRefs` 不带命名空间，也不生成 `ReferenceGrant`，因此引用始终是本地的。由此该 Secret 必须存在于子租户命名空间中——但这并非运维人员手工步骤：通配符 Secret 控制器会自动将运维人员的 Secret 镜像到每个拥有 TLS 终止点的租户命名空间，无需额外配置。**切勿手动创建该 Secret。** 若命名空间中存在并非由控制器写入的同名 Secret，会被视为外部冲突——该命名空间上的复制会不可重试地失败，且仅以 Warning 事件呈现，导致手工副本永久卡死本应由控制器完成的自动同步。
- **走 ingress-nginx 路径的子租户**（默认 `gateway.enabled=false`）受影响最重。该 Secret 名称会传达到所有租户，且一旦非空，应用和系统 Ingress 模板就会移除逐主机 ACME 注解——但 ingress chart 仅向*发布*控制器传递 `default-ssl-certificate`。因此，运行独立 Ingress 控制器（`ingress: true`）的子租户两头落空：应用没有独立证书，控制器也没有默认证书，于是 ingress-nginx 会对该租户内的所有主机提供内置自签名证书。复制 Secret 也无法解决——该参数按命名空间而非按 Secret 判断。该问题记录在 [cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)；在修复之前，如果集群中有子租户运行独立 Ingress 控制器，请勿设置 `wildcardSecretName`。

这正是该模式仅*支持*根租户的原因。但系统并未强制限制其作用范围：Secret 名称通过同一 values 通道传递给所有租户，因此在已有独立 Gateway 子租户的集群中启用该配置时，这些子租户也会随之进入 `existingSecret` 模式——不过已处于边缘终止类的子租户除外，它们会继续保持 [`edge`](#edge-tls-terminated-by-the-class-provider) 模式，因为该模式优先级更高。

第四种模式 [**edge**](#edge-tls-terminated-by-the-class-provider) 则使租户彻底脱离证书管理：TLS 在 Gateway 上游的类提供方处终止，因此控制器不签发 `Issuer` 和 `Certificate`，不引用 Secret，也不渲染 HTTPS 监听器。该模式由租户的 GatewayClass 而非本节中的任何配置项触发，且优先级高于 `existingSecret` 和两种 ACME 模式。

系统开箱支持两个 ACME 服务器：

- `publishing.certificates.issuerName: letsencrypt-prod` → `https://acme-v02.api.letsencrypt.org/directory`
- `publishing.certificates.issuerName: letsencrypt-stage` → `https://acme-staging-v02.api.letsencrypt.org/directory`

其他任何值都会导致 chart 渲染失败。如需支持新的 ACME 提供商，请在 `internal/controller/tenantgateway/reconciler.go` 中仿照现有常量新增 `letsencrypt*Server`（或等效常量），并在 `internal/controller/tenantgateway/renderers.go` 的 `acmeServerForIssuer` 中增加对应映射分支。

### 速率限制

Let's Encrypt 实施按账号和按注册域名的配额限制：

- 每个注册域名每周最多签发 50 张新证书
- 同一主机名集合每周最多签发 5 张重复证书
- 每个账号每 3 小时最多提交 300 个新订单

设置 `publishing.certificates.wildcardSecretName` 可以完全绕开这些配额（该模式不签发任何 ACME 证书），代价是需接受[证书](#certificates)一节中提到的注意事项。当多个租户共享同一顶级域名时，集群可能很快耗尽配额，尤其是在每个发布应用都要消耗一张证书的 HTTP-01 模式下。TLS 透传主机名不计入配额，因为其后端出示自己的证书。缓解措施如下：

- 非生产集群设置 `publishing.certificates.issuerName: letsencrypt-stage`（测试环境配额不影响生产配额）。
- 使用 `tenant.spec.resourceQuotas.count/certificates.cert-manager.io` 限制单个租户可创建的证书数量。
- 切换至 DNS-01，将每个租户的所有应用整合到单张通配符证书下（将证书数从 N 个应用缩减为每个拥有者租户 1 张；继承子租户通过 SAN 扩展并入父租户通配符证书）。
- 离线部署请使用内置的 `selfsigned-cluster-issuer` 或内部 ACME 服务器。

用于约束异常租户的推荐租户级配额配置：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Tenant
spec:
  gateway: true
  resourceQuotas:
    count/certificates.cert-manager.io: "10"
```

## 从 ingress-nginx 迁移

两种模式可以共存。切换按集群（`gateway.enabled`）和按租户（`tenant.spec.gateway`）粒度进行，而非全局一刀切。

### 新建集群

在安装时设置 `gateway.enabled: true`。当所有拥有者租户均设置 `spec.gateway: true` 且其下所有已发布应用均完成迁移后，即可彻底停用 ingress-nginx。

拥有者租户在创建时声明 `spec.gateway: true`，其后代租户无需额外启用即可通过命名空间标签自动继承。

### 存量集群

执行顺序至关重要——在任何 Gateway 尚未就绪前开启 `gateway.enabled: true` 会导致平台托管的暴露服务直接中断。届时 `cozy-*` HTTPRoute 开始渲染且对应的 Ingress 被删除，但它们通过 ParentRef 引用的 Gateway 尚不存在，因此发往 dashboard / keycloak / Kubernetes API / 虚拟机导出 / CDI 上传的外部流量会被丢弃，直到 Gateway 进入 `Programmed` 且（在 ACME 证书模式下）其 Certificate 进入 `Ready`。务必**先**在租户侧启用，**再**切换平台开关。

每个单租户 TenantGateway、其渲染的 Gateway，以及（在 ACME 模式下）其 Issuer 和（在 DNS-01 模式下）通配符 Certificate 均基于固定名称派生——chart 将 `TenantGateway` 固定命名为 `cozystack`，控制器据此派生 `cozystack-gateway`（Issuer）、`cozystack-gateway-tls`（DNS-01 通配符证书）和 `cozystack-http-redirect`（HTTP→HTTPS 重定向路由）。因此无论哪个租户拥有该 Gateway，下文所有 kubectl 命令均使用这些字面名称。

1. 对每个需要拥有 Gateway 的租户（通常至少包含 `tenant-root`），设置 `tenant.spec.gateway: true`。租户 chart 会实例化 `TenantGateway` CR，控制器随之调谐 Gateway 以及（在 ACME 模式下）Issuer 和 Certificate。拥有者租户的后代将通过命名空间标签自动承接父级 Gateway。
2. 等待 Gateway 就绪，并在 ACME 模式下等待 Certificate 就绪。Gateway 名称始终为 `cozystack`：

   ```bash
   kubectl -n <owner-tenant-ns> wait gateway/cozystack --for=condition=Programmed --timeout=5m
   ```

   `Programmed` 所证明的范围比字面看上去要窄。只要 Gateway 拿到了地址**并且**至少有一个监听器被接受，Cilium 就会将其置为 `Programmed`——这并非逐监听器检查。无法解析证书的监听器会被标记为 `ResolvedRefs=False` 并移出已接受集合，但只要还有任意一个监听器存活（在非 edge 模式下 80 端口的纯 `http` 监听器始终存活），Gateway 就会保持 `Programmed`。因此 `Programmed=True` 仅表示负载均衡器已为 Gateway 分配了地址，并不能说明某个 HTTPS 监听器已经找到了它的 Secret。

   `TenantGateway` 自身的 `Ready` 条件才是聚合状态：它综合计算所有监听器的状态，当某个 `certificateRefs` 目标缺失时会报告 `ListenersNotReady`。

   ```bash
   kubectl -n <owner-tenant-ns> get tenantgateway cozystack -o jsonpath='{.status.conditions[?(@.type=="Ready")]}'
   ```

   要查看具体哪个监听器异常，请读取 `TenantGateway` 的逐监听器状态。控制器根据每个监听器的 `Accepted` 和 `Programmed` 条件汇总并记录原因，直接给出答案：

   ```bash
   kubectl -n <owner-tenant-ns> get tenantgateway cozystack \
     -o jsonpath='{range .status.listeners[*]}{.name}{"\t"}{.ready}{"\t"}{.reason}{"\n"}{end}'
   ```

   切勿依据原始 `Gateway` 上的 `ResolvedRefs` 判断健康状态。在本平台上，`cozystack-controller` 会在每个 443 端口监听器的 `allowedRoutes.kinds` 中同时列出 `HTTPRoute` 和 `TLSRoute`（用于防止 Cilium 将监听器合并），而 Cilium 会对此持续报告 `ResolvedRefs=False/InvalidRouteKinds`。这只是表象，既不影响流量也不影响就绪状态，但会导致完全健康的集群上 `ResolvedRefs` 仍显示 `False`。

   在 **edge 模式**下没有 `Certificate` 也没有 Secret 可查——跳过本步剩余内容，Gateway 仅包含 80 端口监听器。

   在 **existingSecret 模式**下同样没有 `Certificate`，请跳过下方的证书等待命令——`kubectl wait` 遇到不存在的对象时不会等待，而是直接报 `NotFound`，容易造成误解。请改为检查运维人员提供的 Secret。Cilium 不检查 Secret 的 `type`，只要求 `tls.crt` 和 `tls.key` 能解析为有效 PEM，因此应直接校验内容而非类型标签：

   ```bash
   kubectl -n <owner-tenant-ns> get secret <wildcardSecretName> \
     -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -subject -dates
   ```

   在 **DNS-01 模式**下只有一张名为 `cozystack-gateway-tls` 的通配符证书：

   ```bash
   kubectl -n <owner-tenant-ns> wait certificate/cozystack-gateway-tls --for=condition=Ready --timeout=10m
   ```

   在 **HTTP-01 模式**下，每张逐监听器 Certificate 都带有控制器打上的 `cozystack.io/per-listener-cert=true` 标签，因此可按集合一并等待：

   ```bash
   kubectl -n <owner-tenant-ns> wait certificate \
     --selector cozystack.io/per-listener-cert=true \
     --for=condition=Ready --timeout=10m
   ```

3. 在平台 Package 上开启 `gateway.enabled: true`。此操作会重新渲染 cert-manager ClusterIssuer 与暴露服务模板。dashboard / keycloak / grafana / alerta / cozystack-api（Kubernetes API）/ vm-exportproxy / cdi-uploadproxy 原有的 `Ingress` 对象会被 Flux 删除并替换为 `HTTPRoute` / `TLSRoute`，并无缝挂载到已处于 Programmed 状态的 Gateway，避免中断窗口。
4. 当所有租户树均完成迁移后，Cozystack 原生服务不再需要 ingress-nginx。针对 `cozystack.ingress-application` 包源的平台级禁用机制正在另行跟踪；目前组合包仍会渲染它，该控制器可作为空操作组件保留给尚未迁移的租户使用。

来自上游内置 chart 的应用（harbor、bucket）通过 `_namespace.gateway` 挂载到其拥有者租户的 Gateway；一旦拥有者设置 `spec.gateway: true`，租户 chart 会自动填充该值并传播给所有继承子租户。

#### 回滚

若需在迁移窗口期回退，在平台 Package 上将 `gateway.enabled` 改回 `false`。`cozy-*` 的 HTTPRoute / TLSRoute 将停止渲染并被 Flux 删除；下一次调谐时同一批 chart 会重新渲染 dashboard / keycloak / grafana / alerta / cozystack-api / vm-exportproxy / cdi-uploadproxy 原有的 `Ingress` 对象，并由 ingress-nginx 接管。对于 `cozy-*` 服务，回滚过程存在与正向迁移类似的短暂中断窗口（HTTPRoute 先被删除，Ingress 随后恢复），因此请预期短暂中断及 Flux 调谐耗时。由 `tenant.spec.gateway: true` 留下的单租户 TenantGateway、Gateway 以及（在 ACME 模式下）Issuer 和 Certificate 不会干扰 ingress-nginx 路径，可原样保留；若要彻底撤销某租户的 Gateway，再将 `tenant.spec.gateway` 设为 `false`，chart 会删除 gateway HelmRelease，控制器随之清理 Gateway（以及由其拥有的 Issuer）。

## 已知限制

- **`existingSecret` 证书模式仅支持根租户，但系统未强制约束范围。** 该 Secret 名称通过集群 values 通道下发至所有租户，因此启用后会一并将拥有独立 Gateway 的子租户切换至该模式（通配符 Secret 控制器会自动将 Secret 复制到其命名空间——手工创建反而会卡死自动复制），而在默认 Ingress 路径下会使运行独立 Ingress 控制器的子租户完全丢失证书，导致 ingress-nginx 提供内置自签名证书。后者属于未修复缺陷：[cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)。
- **多租户共享 LB IP。** 在当前 Cilium 版本下，多个拥有独立 Gateway 的租户无法共享同一个 LB IP：每个拥有者 Gateway 都会申请 `443/TCP`，而端口冲突时 `lbipam.cilium.io/sharing-key` 不会生效（[cilium#21270](https://github.com/cilium/cilium/issues/21270)、[cilium#42756](https://github.com/cilium/cilium/issues/42756)）。在 Cilium 支持 ListenerSet 之前，每个拥有者 Gateway 都需要从管理员管理的分配器获得独立的 LB IP。不过在单个 Gateway 内部，继承机制（父租户与所有继承子租户共享同一 IP）现已正常工作。
- **`TLSRoute` 仍按 `v1alpha2` 写入。** 内置 CRD 集合同时提供 `v1`（存储版本）以及已弃用的 `v1alpha2` 和 `v1alpha3`，因此 `v1` 已可直接使用。平台自身的 TLSRoute 模板以及租户主机名准入策略目前仍使用 `v1alpha2`，迁移属于 Cozystack 自身变更，无上游依赖。
- **DNS-01 通配符要求 DNS 提供商凭据具备每一级顶级域的写权限。** 当深层嵌套的租户树（例如 `tenant-root` → `alice` → `alice-bob`）通过根租户继承 DNS-01 模式时，父租户的 `*.alice.example.org` SAN 要求 ACME 验证在 `_acme-challenge.alice.example.org` 下写入 TXT 记录。如果运维人员未将该子域委派给父租户的 DNS 提供商账号，孙租户顶级域的证书签发就会卡住。HTTP-01 模式不受影响。
- **受支持的 ACME 签发者。** `publishing.certificates.issuerName` 必须为 `letsencrypt-prod` 或 `letsencrypt-stage`（控制器将其映射至对应 ACME 服务器 URL）。如需支持其他 ACME 提供商，请在控制器渲染器中扩展分支。
- **`tenant.spec.host` 校验边界。** 租户无法自行设置主机域名（运行时拦截），但集群管理员若配置失误，仍可能导致租户发布其并不拥有的域名。在 ACME 模式下，由于缺乏 DNS 控制权，ACME 验证会失败，因此不会签发证书也不会发生劫持（但排查时只会看到“Certificate stuck in Pending”）。而在 `existingSecret` 和 `edge` 模式下缺少该安全网：两者都不签发证书，因此不会验证域名归属。在 `existingSecret` 模式下，Gateway 会进入 `Programmed` 并直接返回运维人员的 Secret（无论其包含哪些 SAN）；在 `edge` 模式下，该主机名会直接对外提供服务，路径上仅剩类提供方自身要求的所有权校验。
- **上游应用特性依赖。** harbor / bucket 的部分上游 chart 特性目前仍依赖 ingress-nginx 注解。Cozystack 正在通过上游 PR 持续跟进；这也是部分运维团队短期内仍将 ingress-nginx 与 Gateway API 并行保留的原因。
- **ACME HTTP-01 中 cert-manager 命名空间硬编码。** 80 端口监听器的 `allowedRoutes` 白名单显式写死了 `cozy-cert-manager`。在非默认命名空间运行 cert-manager 的运维人员目前无法配合 Gateway API 使用 HTTP-01——ACME 验证 HTTPRoute 会被拒绝且缺乏直观诊断信息。DNS-01 模式不受影响（不涉及集群内验证 HTTPRoute）。

## 故障排查

### 第一步：列出 TenantGateway

```bash
kubectl get tenantgateway --all-namespaces
# or, using the short name
kubectl get tgw --all-namespaces
```

一旦 `tenant.spec.gateway: true` 完成调谐，拥有者租户的 TenantGateway 就会出现在列表中。若无记录，说明 `apps/tenant` chart 尚未渲染该 CR（请检查 `tenant.spec.gateway` 以及租户命名空间内的 gateway HelmRelease 是否 Ready）；若已存在但处于 `Ready=False`，请以此为入口参考下文排查方案。

### TenantGateway 卡在 `Ready=False` 且原因为 `ReconcileError`

```bash
kubectl -n <tenant-ns> describe tenantgateway cozystack
```

状态条件中的 message 会指明失败步骤。常见原因：

- `gateway <ns>/cozystack exists but is not owned by TenantGateway ...`——检测到与派生名称同名的外部 Gateway 并拒绝接管。请重命名或删除该外部 Gateway，或在确实需要接管时手工将其 `OwnerReference` 指向该 TenantGateway。
- `issuer <ns>/<tgw>-gateway exists but is not owned ...`——外部 Issuer 冲突，处理方式同上。
- `certificate <ns>/... exists but is not owned ...`——外部 Certificate 冲突，处理方式同上。

### Gateway 卡在 `Programmed=False`

```bash
kubectl -n cozy-cilium logs deploy/cilium-operator --tail=100 | grep -i gateway
```

缺少证书 Secret **不会**导致此状态——Gateway 仍保留地址和 `http` 监听器，因此保持 `Programmed`。（edge 模式不解析证书也不渲染 `http` 监听器，同样不适用。）排查证书缺失请查看 `TenantGateway` 的逐监听器状态（`.status.listeners[*].ready` / `.reason`）或其聚合 `Ready` 条件。导致 `Programmed=False` 的真正原因通常是：LoadBalancer Service 尚未分配地址（`AddressNotAssigned`，最为常见）、两个监听器冲突（端口 + 协议 + 主机名相同），或所有监听器同时失败。`gatewayClassName` 未匹配任何已安装类也**不会**落入此处：没有控制器写入状态时，Gateway 会停留在 CRD 默认的 `Accepted` 和 `Programmed` 为 `Unknown`/`Pending`（“Waiting for controller”），症状体现在 `TenantGateway` 上为 `Ready=False` 且原因为 `GatewayNotAccepted`——参见[下文](#gatewayclass-names-that-match-no-installed-class)。

### 配置了集群未安装的 GatewayClass 名称

类选择机制不会校验配置的名称是否对应集群中实际存在的 `GatewayClass`。请先列出已安装的类：

```bash
kubectl get gatewayclass
```

- **`gateway.className` 或 `gateway.tenantSelectableClasses` 中的名称未匹配任何已安装类。** 租户 release 会正常渲染并创建 `Gateway` 对象，但没有控制器认领它，因此它既无地址也无监听器状态。渲染阶段不报错，症状为 `TenantGateway` 停留在 `Ready=False` 且原因为 `GatewayNotAccepted`。
- **`gateway.edgeTerminatedClasses` 中的名称拼写错误。** 匹配不到任何类，edge 模式永远不会生效且无报错提示。实际在上游终止 TLS 的租户会停留在由 solver 和通配符 Secret 决定的模式中，其 Gateway 仍会自行终止 TLS。
- **从 `gateway.tenantSelectableClasses` 移除仍被租户引用的类**，或在仍有租户显式指定旧默认类名时修改 `gateway.className`。该租户的 gateway release 会开始渲染失败，并在错误信息中指明类名与允许集合。其他租户不受影响。
- **任一列表中包含逗号或非字符串条目。** 平台 chart 在渲染阶段失败并指明问题条目。

查看租户实际落地的类和模式：

```bash
kubectl -n <tenant-ns> get tenantgateway cozystack \
  -o jsonpath='{.spec.gatewayClassName}{"\t"}{.spec.certMode}{"\n"}'

kubectl -n <tenant-ns> get gateway cozystack \
  -o jsonpath='{range .spec.listeners[*]}{.name}{"\t"}{.port}{"\t"}{.hostname}{"\n"}{end}'
```

位于边缘终止类上的租户会报告 `certMode: edge`，仅包含 80 端口监听器，且不包含由本控制器创建的 `Certificate` 或 `Issuer`。先前模式遗留的 TLS Secret 不会出现在 `kubectl get certificate,issuer` 输出中——请列出命名空间中类型为 `kubernetes.io/tls` 的 Secret 查找。

### `existingSecret` 模式下 HTTPS 不可用或返回错误证书

此模式下不存在 `Certificate` 对象，因此无法通过 `describe certificate` 排查。常见故障如下：

- **Secret 缺失或名称不匹配。** 检查 Secret 之前，先确认没有人手动创建过它：通配符 Secret 控制器未写入的同名 Secret 会引发外部冲突，在该命名空间上不可重试且仅产生 Warning 事件，导致副本永远无法同步。此外，所有 HTTPS 监听器都会校验失败（`InvalidCertificateRef`）并失去 `Accepted` 状态。端口本身仍保持开放——Cilium 根据 Gateway *spec* 而非已接受子集生成 Envoy 配置，证书通过 SDS 引用提供——因此客户端仍能连上 443 端口，但在 TLS 握手阶段失败（连接重置或空响应），而非收到连接拒绝。Gateway 本身仍保持 `Programmed`，而 `TenantGateway` 会报告 `ListenersNotReady`。
- **Secret 存在但内容不可用。** Secret 缺少 `tls.crt` 或 `tls.key`，或其中内容非有效 PEM 格式时，校验会失败并报 `PEM format error in TLS Certificate`（证书错误）或 `PEM format error in TLS Key`（私钥错误）。注意 Cilium 只校验内容而不检查 `type` 字段。虽仍建议按平台约定以 `kubernetes.io/tls` 类型创建 Secret，但排查问题时无需纠结 `type`，因为链路中没有任何组件读取它。
- **Secret 正常但 SAN 范围过窄。** TLS 握手成功，但客户端报主机名不匹配。单纯的 `*.<apex>` 无法覆盖 `*.<child-apex>`。

`TenantGateway` 会指出*哪个*监听器未就绪（`reason: NotAccepted`），但不包含 Cilium 的详细错误消息。如需查看上述具体原因字符串，请读取原始 `Gateway` 的监听器条件（`.status.listeners[*].conditions[*].message`）或 `cilium-operator` 日志。

```bash
kubectl -n <owner-tenant-ns> get tenantgateway cozystack \
  -o jsonpath='{range .status.listeners[*]}{.name}{"\t"}{.ready}{"\t"}{.reason}{"\n"}{end}'
kubectl -n <owner-tenant-ns> get secret <wildcardSecretName> \
  -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -text | grep -A1 'Subject Alternative Name'
```

### Certificate 卡在 `Ready=False`

```bash
kubectl -n <tenant-ns> describe certificate <cert-name>
kubectl -n <tenant-ns> describe challenge
```

如果 Challenge 的 `HTTPRoute` 状态为 `Accepted=False`，说明 HTTP 监听器的 `allowedRoutes` 白名单未包含 Challenge 所在命名空间——默认预期为始终隐式包含在列表中的 `cozy-cert-manager`。如果 Challenge 报告 ACME 服务器错误，请检查 DNS：`<host>`（HTTP-01）或 `<apex>`、`*.<apex>` 及各子租户 SAN（DNS-01）必须解析至 Gateway 的 LB IP 或由配置的 DNS-01 提供商正确响应。

### HTTPRoute 因 `HostnameConflict` 被拒绝

```bash
kubectl -n <tenant-ns> describe httproute <route-name>
```

在 `Status.Parents` 下查找 `controllerName: gateway.cozystack.io/tenantgateway-controller` 且 `Reason: HostnameConflict` 的条目。消息中会列出冲突的主机名以及拥有该主机名的路由。同顶级域冲突按 `cozy-*` 优先原则裁决，落败方必须更换主机名。此机制仅适用于 HTTP-01 模式——其余模式下控制器不写入此类状态，因此未看到 `HostnameConflict` 条目只表示该机制未运行，并不代表没有冲突。

### 准入拒绝：“Gateway listener hostname must equal...”

第 2 层（`cozystack-gateway-hostname-policy`）拒绝了该 Gateway，因为某个监听器的主机名与 Gateway 所在命名空间的 `namespace.cozystack.io/host` 不匹配。请修正监听器主机名，或（若命名空间标签有误）通过可信调用方更新租户的 `spec.host`。

### 准入拒绝：“HTTPRoute must declare spec.hostnames, and each hostname must equal...”

第 5 层拒绝了该路由。报错消息以路由类型 `HTTPRoute`、`TLSRoute` 或 `GRPCRoute` 开头，原因必为以下两者之一：路由未声明 `spec.hostnames`（或为空列表），或某个主机名超出了命名空间 `namespace.cozystack.io/host` 标签所限定的顶级域范围。请显式在顶级域下填写路由主机名而不要依赖监听器主机名，或将该路由移至标签覆盖目标主机名的命名空间。

### 准入拒绝：“tenant.spec.host can only be set...”

非可信调用方尝试设置 `tenant.spec.host`。请将 `spec.host` 留空（从父租户继承），或由集群管理员应用该 Tenant。

### 继承子租户的 HTTPRoute 未被父租户 Gateway 接受

```bash
kubectl get namespace <child-tenant-ns> -o jsonpath='{.metadata.labels.namespace\.cozystack\.io/gateway}{"\n"}'
kubectl -n <owner-tenant-ns> describe gateway cozystack
```

如果子命名空间的 `namespace.cozystack.io/gateway` 标签为空，或与拥有者租户的命名空间名（例如 `tenant-root`、`tenant-alice`，即完整命名空间名而非裸租户名）不匹配，监听器的 `allowedRoutes` 选择器就不会放行该路由。该标签由 `apps/tenant` chart 写入；请确认租户资源存在、chart 已成功调谐，且父租户（或更高层祖先）已设置 `spec.gateway: true`。

### Gateway Service 的 LoadBalancer IP 处于 `<pending>`

在内置 Cilium 类上，单租户 Gateway 会自动创建一个 LoadBalancer Service，并从集群管理员配置的 LB 分配器获取 IP。`<pending>` 状态表示分配器尚未分配 IP。（通过出站连接发布 Gateway 的类不会创建此类 Service，本节不适用。）常见原因：

- 集群中未配置任何分配器（无 MetalLB 地址池、无 Cilium LB-IPAM 地址池、也未预先固定 externalIP）。Cozystack 不会自动渲染分配器清单，需要运维人员在平台层自行配置。
- 分配器已配置，但地址池已耗尽（池中所有地址均已被占用）。
- Service 请求了一个特定地址（由运维人员设置了 `loadBalancerIP`），但该地址不在分配器管理范围内。

执行 `kubectl -n <tenant-ns> describe svc cilium-gateway-cozystack` 可查看相关事件，具体分配器的决策日志也会记录在此。

## 参见

- 上游 Gateway API 规范：[gateway-api.sigs.k8s.io](https://gateway-api.sigs.k8s.io/)
- Cilium Gateway API 文档：[docs.cilium.io/.../gateway-api](https://docs.cilium.io/en/stable/network/servicemesh/gateway-api/gateway-api/)
- Cilium LB-IPAM 共享键：[docs.cilium.io/.../lb-ipam](https://docs.cilium.io/en/stable/network/lb-ipam/#sharing-keys)
- KEP-5707（`Service.spec.externalIPs` 弃用）：[kubernetes/enhancements#5707](https://github.com/kubernetes/enhancements/issues/5707)
- Let's Encrypt 速率限制：[letsencrypt.org/docs/rate-limits](https://letsencrypt.org/docs/rate-limits/)
