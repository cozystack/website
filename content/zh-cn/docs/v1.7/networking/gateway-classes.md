---
title: 租户 Gateway 的 GatewayClass 选择与 TLS 终止
linkTitle: GatewayClass 选择
description: 介绍租户如何选择 GatewayClass、GatewayClass 对 TLS 终止方式的影响，以及如何在不同类之间迁移租户。
weight: 16
source_digest: sha256:76fae64502d7a8fcd2d788d140e5e367c9026d619aa6eefcf9fb1545a1e9d576
l10n: mt
translation_review: auto-reviewed
---

拥有独立 Gateway 的租户（`tenant.spec.gateway: true`）会获得一个绑定到特定 `GatewayClass` 的 `Gateway` 对象。所选的 `GatewayClass` 决定了由谁负责编程数据平面，进而决定了 TLS 是在 Gateway 自身终止，还是由其前端组件终止。本文介绍面向运维人员的相关配置：限定可选范围的平台 values、租户侧的选择字段、不同证书模式的含义、在不同类之间迁移时对证书和 Secret 的影响，以及当配置名称与集群已安装类不一致时的故障表现。

有关单租户 Gateway 的 chart 级参考信息（继承机制、监听器形态、安全模型、ACME 速率限制等），请参阅 [`packages/extra/gateway/README.md`](https://github.com/cozystack/cozystack/blob/main/packages/extra/gateway/README.md)。

## 平台 values

平台 values 中 `gateway` 下的三个配置项限定了租户 Gateway 可以使用哪些类：

```yaml
gateway:
  enabled: true
  className: cilium
  tenantSelectableClasses: []
  edgeTerminatedClasses: []
```

- `className`——租户未指定其他类时，每个租户 Gateway 默认使用的类。默认为平台内置的 Cilium 类。
- `tenantSelectableClasses`——允许租户自行指定的额外类名称列表。为空（默认）表示租户只能使用平台默认类。
- `edgeTerminatedClasses`——由其提供方在 Gateway 上游终止 TLS 的类名称列表。某类是否属于该列表，是使租户进入 edge 模式的唯一条件。

这三个配置项会通过平台 values 通道传递至单租户 gateway chart，分别对应 `_cluster.gateway-class-name`、`_cluster.gateway-tenant-classes` 和 `_cluster.gateway-edge-classes`。由于两个列表在传递时会以逗号拼接，因此包含逗号的类名会在平台渲染阶段直接报错，而不会被静默拆分为两个名称。

`gateway.enabled` 是独立开关，并非上述配置的前置条件：它用于将平台自身发布的服务从 Ingress 迁移至 Gateway API，并将 ACME `ClusterIssuer` 的 HTTP-01 solver 指向发布租户的 Gateway。而租户 Gateway 的创建仅取决于 `tenant.spec.gateway`。

## 租户如何选择类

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

本文中的 `edge-tunnel` 仅用作占位示例，代表一个由控制器在集群外部终止 TLS 并将明文转发至 Gateway 的 GatewayClass。请将其替换为你自己的边缘终止控制器注册的类名。

该字段仅对拥有独立 Gateway 的租户生效。继承型租户（`gateway` 未设置或为 `false`）通过拥有 Gateway 的最近祖先租户发布服务，并沿用该祖先所选的类，因此其自身的 `gatewayClass` 字段不会生效。将 `gatewayClass` 留空将选用 `gateway.className`。

租户可指定的集合为 `gateway.tenantSelectableClasses` 加上当前的 `gateway.className`，因此租户始终可以显式指定默认类。填写集合之外的任何值都会导致该租户的 gateway release 在渲染阶段失败（错误信息会列出所填类名与允许集合），且不会影响其他租户。设置此允许列表的原因在于：`Tenant` 是租户可写资源，而 `GatewayClass` 是集群级资源；如果没有该限制，租户就能将自身 Gateway 绑定到集群中注册的任意类，包括管理员仅供内部流量使用的类。

## 类所决定的内容：证书模式

`TenantGateway.spec.certMode` 为派生字段，不由租户直接填写。gateway chart 按以下优先级顺序解析，首个命中项生效：

| 条件 | `certMode` | 控制器签发的内容 |
| --- | --- | --- |
| 解析出的类位于 `gateway.edgeTerminatedClasses` 中 | `edge` | 不签发任何资源 |
| 设置了 `publishing.certificates.wildcardSecretName` | `existingSecret` | 不签发任何资源；直接引用运维人员提供的 Secret |
| `publishing.certificates.solver: dns01` | `dns01` | 每个租户签发一个通配符 `Certificate` |
| 其他情况 | `http01` | 每个发布的主机名签发一个 `Certificate`，下述透传主机名除外 |

在 `http01` 模式下，被 TLS 透传监听器占用的主机名是逐主机名规则的例外。无论该监听器上是否已附加 `TLSRoute`，此类主机名都不会生成 HTTPS 终止监听器或 `Certificate`，因为后端会提供自己的证书，Gateway 自身从不持有该域名的私钥。当 `gateway.enabled` 开启时，内置的 `tlsPassthroughServices` 默认值会将 `publishing.exposedServices` 中列出的 `api`、`vm-exportproxy` 和 `cdi-uploadproxy` 置于发布租户 Gateway 的这一位置，升级时会回收先前覆盖它们的 `Certificate` 对象。其他租户不会渲染这些监听器，因此子租户在同名主机名上的 `HTTPRoute` 会保留其监听器。具体变更与应对方式详见 `packages/extra/gateway/README.md`。

因此，`edge` 优先级高于运维人员提供的通配符 Secret，后者又高于 solver 配置。在 `edge` 模式下，系统完全不会读取 solver、DNS-01 提供方及 issuer-name 等输入，因此这些字段中存在不受支持的值也不会导致租户 release 失败。`existingSecret` 同样会跳过这些校验；只有 `http01` 和 `dns01` 会拒绝无效的 solver、提供方或签发者名称。

## edge 模式对 Gateway 的影响

- Gateway 仅监听 80 端口。其监听器包括用于 `*.<apex>` 的 `edge`、用于 `<apex>` 的 `edge-apex`，以及为每个继承子租户创建、匹配该子租户 `*.<child-apex>` 的 `edge-child-*`。不创建 443 端口监听器，也不创建无主机名的 80 端口监听器。
- 不创建单租户 ACME `Issuer` 和 `Certificate`。
- 不创建 HTTP 到 HTTPS 的重定向 `HTTPRoute`。重定向由边缘层负责完成。
- 不会将 `tlsPassthroughServices` 写入 `TenantGateway`，也不会渲染任何透传监听器，因此租户 Kubernetes API、虚拟机导出和 CDI 上传端点不会通过此类 Gateway 发布。拥有这些端点的包仍会创建对应的 `TLSRoute` 对象，但它们在该 Gateway 上匹配不到任何监听器。
- 应用的 `HTTPRoute` 仍按主机名正常挂载——edge 监听器携带与其余模式下 HTTPS 监听器相同的命名空间选择器。

最后一点的影响范围需要单独说明，且仅在相关端点通过 Gateway 发布时适用。上述各端点仅在 `gateway.enabled` 开启且其名称仍在 `publishing.exposedServices` 中时才会渲染 `TLSRoute`；在默认 `gateway.enabled: false` 时不会生成此类路由，也就没有影响。当两个条件同时满足时，若将 `gateway.className` 设为边缘终止类，发布租户也会随之进入该模式，从而导致平台自身端点停止发布：`api.<root-host>` 的 `TLSRoute` 固定绑定到 `tls-api` 监听器，而 edge Gateway 不存在该监听器，于是租户 Kubernetes API 停止对外服务——虚拟机导出与 CDI 上传亦然。渲染阶段不会报错，问题只会在路由自身状态中暴露出来，控制器会将其置为 `Accepted=False` 且原因为 `NoMatchingParent`。仅将子租户放到边缘类上即可避免此问题，因为平台自身路由仍指向发布租户的 Gateway。

将某个类列入 `gateway.edgeTerminatedClasses` 属于对该类行为的声明，平台不会对其加以校验。如果将内置的 `cilium` 类放入该列表，其 Gateway 将在公网地址上以纯 HTTP 提供所有应用主机名，既无重定向也无证书。请仅将确实在 Gateway 前端终止 TLS 的提供方类列入该列表。

## 在不同类之间迁移租户

迁入边缘终止类后，在下一次调谐时发生如下变化：

| 对象 | 处理方式 |
| --- | --- |
| 单租户 ACME `Issuer` | 删除 |
| 逐监听器及通配符 `Certificate` 对象 | 删除 |
| 由这些 `Certificate` 签发的 TLS Secret | 保留在命名空间中，不再被引用 |
| HTTP 到 HTTPS 重定向 `HTTPRoute` | 删除 |
| `publishing.certificates.wildcardSecretName` 的副本 | 从该租户命名空间中删除 |
| 控制器先前写入的路由状态条件 | 声明了主机名的已挂载 `TLSRoute` 翻转为 `Accepted=False`（原因 `NoMatchingParent`）；无主机名的 `TLSRoute` 以及所有已挂载的 `HTTPRoute` 则移除控制器自身写入的状态条目 |

所有删除操作均受所有权保护：并非由本控制器创建的同名对象会被原样保留。

TLS Secret 之所以得以保留，是因为此处部署的 cert-manager 使用了 `enableCertificateOwnerRef: false`，因此 `Certificate` 并不拥有它所签发出的 Secret。所有模式切换均遵循此行为，并非 edge 模式独有。清理遗留 Secret 需由运维人员手动执行。

通配符 Secret 副本被回收，是因为该命名空间不再作为 TLS 终止点。不过以下三种情况仍会保留该副本：命名空间同时拥有一个 Ingress 控制器（仍需本地终止 TLS）；命名空间包含多个 `TenantGateway` 且其中至少有一个不在边缘终止类上；命名空间中的 `TenantGateway` 对象无法列举，或命名空间带有 Gateway 拥有者标签但尚未创建 `TenantGateway`（防止瞬时读取失败误删 Gateway 可能仍在使用的密钥）。

迁出边缘终止类后，系统会按新模式的要求恢复对应资源：在 `http01` 或 `dns01` 模式下恢复 ACME `Issuer` 和 `Certificate`，在任何非 edge 模式下恢复重定向路由，并在设置了 `publishing.certificates.wildcardSecretName` 时恢复通配符 Secret 副本。随着透传监听器恢复，`TLSRoute` 的状态条件也会同步恢复：`http01` 会根据收集到的主机名声明重新评估这些路由，而 `dns01` 与 `existingSecret` 不收集声明，因此会清除旧状态条目，避免在已正常服务的监听器上残留撤回标记。`existingSecret` 自身不签发 `Issuer` 和 `Certificate`，因此从 `edge` 迁入 `existingSecret` 仅会恢复 Secret 副本和重定向路由。

迁移的两部分之间并无先后顺序保证。通配符 Secret 控制器监听 `TenantGateway`，一旦 `certMode` 变更就会立即清理副本；而 `Gateway` 本身要等租户的 HelmRelease 调谐完成后才重新渲染，类控制器则在此之后重新编程数据平面。因此，迁离 `existingSecret` 的租户在短暂窗口内可能仍在通过 HTTPS 监听器提供服务，但其引用的 Secret 已被删除。

## 当配置名称与已安装类不一致时

此机制不会检查配置的类名是否对应集群中实际存在的 `GatewayClass`。在向上述三个配置项写入名称之前，请先运行 `kubectl get gatewayclass`。

- **`className` 或 `tenantSelectableClasses` 中的名称未匹配任何已安装类。** 租户的 release 会正常渲染并创建 `Gateway` 对象，但没有任何控制器认领它，因此它既无地址也无监听器状态。渲染阶段不会报错；表现为 `TenantGateway` 持续处于 `Ready=False`，原因为 `GatewayNotAccepted`。
- **`edgeTerminatedClasses` 中的名称拼写错误。** 由于匹配不到任何类，edge 模式永远不会生效，且没有任何提示。实际在上游终止 TLS 的租户会停留在由 solver 和通配符 Secret 决定的模式中，其 Gateway 仍会自行终止 TLS。
- **从 `tenantSelectableClasses` 中移除了某个仍被租户引用的类。** 该租户的 gateway release 将开始渲染失败，其他租户不受影响。
- **在仍有租户指定旧默认类名时修改了 `className`。** 允许集合为*当前*默认值加上 `tenantSelectableClasses`，因此旧指定值会失效，导致该租户的 gateway release 失败。请先将旧类名加入 `tenantSelectableClasses` 再修改默认值，或先更新对应租户。
- **某个类的 `status.supportedFeatures` 列出了支持的特性但不包含 `TLSRoute`。** 在该类上渲染 TLS 透传监听器的租户 Gateway 会报告 `Ready=False`，原因为 `GatewayClassUnsupported` 并指明类名，因为没有任何组件会承载这些监听器。完全未列出特性的类不做此判断，以兼容早于该字段的实现。
- **发布租户选择的类与 `className` 的 TLS 终止方式不一致。** 双向均在渲染阶段被拒绝。集群级 ACME `ClusterIssuer` 将 HTTP-01 solver 指向发布租户的 Gateway，而该 solver 是否固定绑定 `sectionName: http` 仅取决于 `gateway.className`——租户自身的选择不会通过该通道传递。若发布租户自行切换到边缘类，solver 仍会绑定到其 Gateway 已不再渲染的 `http` 监听器上，导致集群内所有 HTTP-01 证书停止签发且没有任何状态明确指出原因。请改用修改 `gateway.className`。发布租户即 `publishing.ingressName` 指定的命名空间，默认为 `tenant-root`。
- **任一列表中包含逗号或非字符串条目。** 平台 chart 会在渲染阶段失败并指明问题条目。

## 检查租户实际落地的类

```bash
kubectl get gatewayclass

kubectl --namespace tenant-acme get tenantgateway cozystack \
  --output jsonpath='{.spec.gatewayClassName}{"\t"}{.spec.certMode}{"\n"}'

kubectl --namespace tenant-acme get tenantgateway cozystack \
  --output jsonpath='{range .status.conditions[?(@.type=="Ready")]}{.status}{"\t"}{.reason}{"\n"}{end}'

kubectl --namespace tenant-acme get gateway cozystack \
  --output jsonpath='{range .spec.listeners[*]}{.name}{"\t"}{.port}{"\t"}{.hostname}{"\n"}{end}'

kubectl --namespace tenant-acme get certificate,issuer
```

运行在边缘终止类上的租户会报告 `certMode: edge`，仅显示 80 端口监听器，且不包含由本控制器创建的 `Certificate` 或 `Issuer`。此前模式遗留的 TLS Secret 不会出现在最后一条命令的输出中——请列出命名空间内类型为 `kubernetes.io/tls` 的 Secret 进行查找。
