---
title: 平台 Package 参考
linkTitle: 平台 Package
description: Cozystack 平台 Package 参考文档，定义 Cozystack 安装与运维的核心配置值。
weight: 10
aliases:
- /docs/v1.7/install/cozystack/configmap
- /docs/v1.7/operations/configuration/configmap
source_digest: sha256:a3fb6e54deacd0391ab32a3efe76e88c03cb99d77cea7a0367e30b5f3a31709a
l10n: mt
translation_review: auto-reviewed
---

本页说明 Cozystack 平台 Package 的作用，并提供其配置值的完整参考。

Cozystack 的主配置由一个 `Package` 自定义资源定义。
该 Package 包含 [Cozystack 变体](/docs/v1.7/operations/configuration/variants/)与[组件设置](/docs/v1.7/operations/configuration/components/)、核心网络配置、暴露的服务以及其他选项。


## 示例

以下配置示例采用 `isp-full` 变体安装 Cozystack，根域名为“example.org”，并对外暴露 Cozystack 控制台与 API 供用户访问：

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
          host: "example.org"
          apiServerEndpoint: "https://api.example.org:443"
          exposedServices:
            - dashboard
            - api
        networking:
          podCIDR: "10.244.0.0/16"
          podGateway: "10.244.0.1"
          serviceCIDR: "10.96.0.0/16"
          joinCIDR: "100.64.0.0/16"
```


## 参考

### Package 级字段

| 字段 | 说明 |
| --- | --- |
| `spec.variant` | 安装所使用的变体（例如 `isp-full`、`isp-full-generic`、`isp-hosted`、`isp-slim`、`isp-slim-generic`、`isp-hosted-slim`）。 |

### 平台配置值（`spec.components.platform.values.*`）

#### 发布（Publishing）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `publishing.host` | `"example.org"` | Cozystack 下所有服务（如控制台、Grafana、Keycloak 等）的主域名。 |
| `publishing.apiServerEndpoint` | `""` | 用于为用户生成 kubeconfig 文件。建议使用可路由的 FQDN 或 IP 地址，而非仅限本地的地址。示例：`"https://api.example.org"`。 |
| `publishing.exposedServices` | `[api, dashboard, vm-exportproxy, cdi-uploadproxy]` | 要暴露的服务列表。可选值：`api`、`dashboard`、`cdi-uploadproxy`、`vm-exportproxy`。 |
| `publishing.ingressName` | `"tenant-root"` | 用于暴露服务的 Ingress 控制器。 |
| `publishing.externalIPs` | `[]` | 指定 Ingress 控制器使用的外部 IP 列表。如果未指定，默认使用 LoadBalancer Service。 |
| `publishing.loadBalancerClass` | `""` | 主机 Ingress 的原生 `loadBalancerClass`。当 `publishing.externalIPs` 为空时，主机 Ingress 会将其 Service 发布为 `type: LoadBalancer`；此项指定应由哪个 LoadBalancer 控制器的 `loadBalancerClass` 来接管。管理员需在带外预先配置匹配的地址池或通告器（MetalLB `IPAddressPool`、Cilium LB-IPAM 地址池或云负载均衡器）。留空（默认）则由集群默认的 LoadBalancer 控制器认领该 Service。`spec.loadBalancerClass` 不可变：在主机 Ingress Service 已作为 `type: LoadBalancer` 存在的集群上，设置、修改或清空该值均需要重新创建一次该 Service。在重建之前，主机 Ingress 命名空间中的 `ingress` HelmRelease 会调谐失败，并在错误信息中给出确切的 `kubectl delete service` 命令。当 `publishing.externalIPs` 非空时，主机 Ingress Service 保持 `ClusterIP` 类型，该值会被静默忽略。此配置是从 Kubernetes v1.36 已弃用的 `Service.spec.externalIPs`（KEP-5707）迁出的路径。移除将分阶段推进：`AllowServiceExternalIPs` 特性门控在 v1.36 中默认开启，随后默认改为 **false**（KEP 目标：v1.40），届时 kube-proxy 将不再为该字段编写规则——API 仍会接受它，导致 Service 看似健康但实际无流量到达。后续阶段将彻底锁定关闭该门控、移除 kube-proxy 支持，最终移除该门控及 `DenyServiceExternalIPs` 准入控制器。KEP 对后续版本仅给出了大致预期，v1.36 公告也仅承诺“未来的某个次版本”，因此应将默认值翻转为 false 视为最后期限，并在该次升级**之前**将主机 Ingress 从 `publishing.externalIPs` 迁出，而非押注于具体版本号。 |
| `publishing.ingressNameAdmin` | `""` | 系统组件（目前仅 Keycloak）挂载其管理路由所用的**独立**管理入口名称——例如绑定在私有 IP 上、无法从公网访问的入口。在 Gateway 路径上，该值为命名空间名称（内含名为 `cozystack` 的 `Gateway`）；在 ingress-nginx 路径上，该值为 `ingressClassName`。两者名称一致，因为 Cozystack 以租户命名空间命名每个 ingressClass。留空（默认）会将管理端点保留在 `publishing.ingressName` 上。两点注意事项：Cozystack **不会**自动创建管理 Gateway，需先在带外创建，否则管理路由将无处挂载；且仅当设置了 Keycloak 的 `ingress.adminHost` 时管理路由才会渲染，因此单独设置此键不会生效。 |
| `publishing.certificates.solver` | `"http01"` | 默认 letsencrypt 签发器的 ACME 验证方式。可选值：`http01`、`dns01`。 |
| `publishing.certificates.issuerName` | `"letsencrypt-prod"` | 系统 Helm release 使用的 TLS 证书 `ClusterIssuer` 名称。 |
| `publishing.certificates.wildcard` | `false` | 默认 ingress-nginx 路径（`gateway.enabled=false`）下可选启用的共享通配符证书。当设为 `true`、使用 `solver=dns01` 且未设置 `publishing.certificates.wildcardSecretName` 时，平台会通过 DNS-01 `ClusterIssuer` 签发一张覆盖 `*.<root-host>` 和 `<root-host>` 的 `Certificate`，并将其作为 Ingress 控制器的默认 SSL 证书，使系统服务不再按主机逐一申请 ACME 证书——在大规模场景下避免触及 Let's Encrypt 速率限制，并与 Gateway API 路径保持一致。在 `http01` 下（无法签发通配符证书）以及 `gateway.enabled=true` 时（由 `TenantGateway` 控制器签发通配符证书）均会忽略此项。启用后，签发的 Secret 名称会通过与 `publishing.certificates.wildcardSecretName` 相同的集群 values 通道下发，因此同样存在子租户风险及未修复缺陷（[cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)）：全集群所有租户的系统 Ingress 都会放弃各自的按主机 ACME 证书，但通配符证书仅由发布控制器提供。运行独立 Ingress 控制器（`ingress: true`）的子租户将失去证书并转而使用 ingress-nginx 内置自签名证书；继承共享控制器的子租户则会遭遇主机名不匹配，因为单层通配符 `*.<root-host>` 无法覆盖嵌套的 `<service>.<tenant>.<root-host>` 或其他域名下的自定义 `ingress.host`。仅在所有暴露的主机均被覆盖且无子租户运行独立 Ingress 控制器时启用。默认关闭，防止 `dns01` 集群在升级时被静默切换。 |
| `publishing.certificates.wildcardSecretName` | `""` | 运维人员预先提供的通配符 TLS Secret。设置后，平台服务与根租户的 Ingress/Gateway 会使用这个已存在的 Secret，而不再逐主机申请 ACME 证书（values 通道中仅传递 Secret 名称，绝不传递私钥内容），且此项优先级高于 `publishing.certificates.wildcard`。列在 `gateway.edgeTerminatedClasses` 中的 `GatewayClass` 优先级高于这两者：对应租户的 Gateway 不会提供任何 Secret。该 Secret 必须位于发布命名空间（默认为 `tenant-root`），在 `tls.crt` / `tls.key` 下保存有效的 PEM 数据（虽仅校验内容，建议以 `kubernetes.io/tls` 类型创建），并覆盖所有对外提供服务的主机名。**作用域面向根租户但未强制限制**——该名称会传递到所有租户，因此运行独立 Ingress 控制器的子租户可能会回退到自签名证书（[cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)）。完整行为与三种子租户情形请参阅 [Gateway API → 证书](/docs/v1.7/networking/gateway-api/#certificates)。留空以保持 ACME 自动签发。 |
| `publishing.certificates.dns01.provider` | `"cloudflare"` | `solver=dns01` 时使用的 DNS-01 提供商。可选值：`cloudflare`、`route53`、`digitalocean`、`rfc2136`。按租户隔离的 Issuer（由 `cozystack-controller` 根据 `TenantGateway` CR 渲染）和传统 Ingress 流程所用的集群级 `letsencrypt-prod` / `letsencrypt-stage` `ClusterIssuer` 均读取此项。 |
| `publishing.certificates.dns01.cloudflare.secretName` | `"cloudflare-api-token-secret"` | 保存对根区域具备 `Zone:Read` 和 `Zone:DNS:Edit` 权限的 Cloudflare API 令牌的 Secret 名称。 |
| `publishing.certificates.dns01.cloudflare.secretKey` | `"api-token"` | Secret 中保存 API 令牌的键名。 |
| `publishing.certificates.dns01.route53.region` | `""` | Route53 托管区域所在的 AWS 区域。当 `provider=route53` 时必填。 |
| `publishing.certificates.dns01.route53.accessKeyID` | `""` | IAM 访问密钥 ID。使用 IRSA / 实例配置文件时可选。 |
| `publishing.certificates.dns01.route53.secretName` | `""` | 保存 IAM 秘密访问密钥的 Secret 名称。使用 IRSA / 实例配置文件时可选。 |
| `publishing.certificates.dns01.route53.secretKey` | `"secret-access-key"` | Route53 Secret 中保存秘密访问密钥的键名。 |
| `publishing.certificates.dns01.digitalocean.secretName` | `"digitalocean-api-token-secret"` | 保存对根域名具备写入权限的 DigitalOcean API 令牌的 Secret 名称。 |
| `publishing.certificates.dns01.digitalocean.secretKey` | `"access-token"` | Secret 中保存 DigitalOcean 令牌的键名。 |
| `publishing.certificates.dns01.rfc2136.nameserver` | `""` | 接受 RFC 2136 动态更新的权威域名服务器地址（`host:port`）。当 `provider=rfc2136` 时必填。 |
| `publishing.certificates.dns01.rfc2136.tsigKeyName` | `""` | 授权动态更新的 TSIG 密钥名称。当 `provider=rfc2136` 时必填。 |
| `publishing.certificates.dns01.rfc2136.tsigAlgorithm` | `"HMACSHA256"` | TSIG HMAC 算法。 |
| `publishing.certificates.dns01.rfc2136.secretName` | `""` | 保存 TSIG 密钥内容的 Secret 名称。当 `provider=rfc2136` 时必填。 |
| `publishing.certificates.dns01.rfc2136.secretKey` | `"tsig-secret-key"` | Secret 中保存 TSIG 密钥的键名。 |
| `publishing.serviceDomain` | `""` | 控制台在应用的 **Services** 选项卡中追加到 LoadBalancer Service 名称之后的 DNS 后缀，在外部 IP 下方显示为 `<service-name>.<serviceDomain>`（例如名为 `demo` 的 PostgreSQL 发布显示为 `demo-external-write.svc.example.org`）。仅作展示用途：平台不会为其创建任何 DNS 记录。请仅在你的 DNS 已将该名称精确解析到对应 Service 的 LoadBalancer IP（例如配置了匹配 FQDN 模板的 external-dns）时设置。CoreDNS 的 `k8s_external` 区域不适用，因为它解析的是 `<service>.<namespace>.<zone>`，无法匹配此后缀格式。该名称也不同于应用 Chart 写入证书的 `<release>.<tenant host>`，除非运维人员手动对齐 DNS 与证书，否则 TLS 客户端可能遇到 SAN 不匹配。该后缀是集群级的，因此不同租户下的同名发布会显示相同的主机名。留空（默认）则不显示主机名。 |
| `publishing.proxyProtocol` | `false` | 在主机 ingress-nginx 上启用 PROXY 协议，并自动部署 [ouroboros](/docs/v1.7/networking/hairpin-proxy-protocol/) 修复由此引发的 Hairpin-NAT 问题。开启此标志前，位于 ingress-nginx 前端的上游四层负载均衡器必须已经注入 PROXY-v1 头部；验证方法与禁用流程请参阅链接页面。 |
| `publishing.proxyProtocolAcknowledgeUnclean` | `false` | 主机禁用路径上 `helm.sh/resource-policy: keep` 不对称行为的确认开关。将 `publishing.proxyProtocol` 从 `true` 改回 `false` 会停止输出 `cozystack.ouroboros` Package CR，但不会卸载现有实例——平台渲染将会失败，直至手动删除该 Package CR（从而触发 Chart 的 pre-delete 清理 hook），或将此标志设为 `true` 以确认运维人员已妥善处理该不对称状态。完整流程请参阅 [hairpin-proxy-protocol → 禁用路径](/docs/v1.7/networking/hairpin-proxy-protocol/#disable-path)。 |

上表刻意未列出 `publishing.exposure`：该键仅存在于 v1.4，并在 v1.5 发布前已被移除。它在 v1.4 集群上仍可工作，但自 v1.5 起不再起作用——空的 `publishing.externalIPs` 本身就会生成 `LoadBalancer` Service，且自 v1.6 起可通过 `publishing.loadBalancerClass` 选择负责该 Service 的控制器。从 v1.4 升级时请删除该键，并检查主机 Ingress Service 的实际形态。在 v1.4 上配置了 `publishing.exposure: loadBalancer` 的集群原本拥有 `externalTrafficPolicy: Local` 的 `LoadBalancer` Service；自 v1.5 起该键被忽略，若集群同时设置了 `publishing.externalIPs`，则会静默退回为 `externalTrafficPolicy: Cluster` 的 `ClusterIP` Service，并停止保留客户端源 IP。

#### 网络（Networking）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `networking.clusterDomain` | `"cozy.local"` | 集群内部域名。 |
| `networking.podCIDR` | `"10.244.0.0/16"` | 为 Pod 分配 IP 所用的 Pod 子网。仅由 Kube-OVN 使用：在 `isp-hosted` 及精简（slim）变体上会被忽略。在 Kube-OVN 变体上，该子网末尾的 /21 地址块会保留给 Cilium 路由器及 Gateway API Ingress 使用且 Kube-OVN 不再从中分配地址，因此前缀必须为 /20 或更短。每个节点从该 /21 块中占用一个 /29，使这些变体的节点数上限为 256。 |
| `networking.podGateway` | `"10.244.0.1"` | Pod 子网的网关地址。仅适用于 Kube-OVN。 |
| `networking.serviceCIDR` | `"10.96.0.0/16"` | 为 Service 分配 IP 所用的服务子网。仅适用于 Kube-OVN。 |
| `networking.joinCIDR` | `"100.64.0.0/16"` | 用于节点与 Pod 间网络通信的 `join` 子网。详情请参阅 [kube-ovn] 文档。仅适用于 Kube-OVN。 |
| `networking.kubeovn.MASTER_NODES` | `""` | 以逗号分隔的 KubeOVN 主节点 IP 列表。默认情况下，KubeOVN 使用 `lookup` 按 `node-role.kubernetes.io/control-plane` 标签查找控制平面节点。在全新集群上，`lookup` 可能返回空结果，可设置此项进行覆盖。 |
| `networking.stageCniPlugins` | 未设置（开启） | 将 multus 镜像中的上游参考 CNI 插件（`bridge`、`macvlan`、`ipvlan` 等）安装到每个节点的 `/opt/cni/bin`，使 Multus NetworkAttachmentDefinition 能够委派给这些插件。Talos 仅自带其中一部分，通用 Linux 则完全不作保证。未设置表示开启；若节点的 `/opt/cni/bin` 由其他机制管理，请设为 `false`。可接受的拼写包括 `true`/`yes`/`on`/`1` 和 `false`/`no`/`off`/`0`，其他任何值都会导致整个平台渲染失败。开启时，每次 Multus Pod 重建都会重新覆盖这些插件。 |
| `networking.multus.resources` | 未设置 | `kube-multus` 容器的资源配置，与 multus Chart 默认值合并（默认请求 `100m` CPU 和 `100Mi` 内存，内存上限 `4Gi`，无 CPU 上限）。未设置则保持默认值。非映射类型的值会导致平台渲染失败，且 multus 发布若缺少内存上限和内存请求也会拒绝渲染。 |
| `networking.encryption.enabled` | `false` | 可选启用跨节点 Pod 间流量的网络层加密（无论工作负载本身是否使用 TLS）。在由 Kube-OVN 负责数据平面的 `isp-full` 和 `isp-full-generic` 上，该项为 Geneve 覆盖网络开启 Kube-OVN IPsec；Kube-OVN 通过 Kubernetes CSR API 自行置备 IPsec CA 和各节点证书，无需配置 cert-manager。`isp-slim` 和 `isp-slim-generic` 会拒绝该选项并使平台渲染失败，因为其纯 Cilium 数据平面尚未接入加密配置。在 Cozystack 不管理 CNI 的 `isp-hosted` 和 `isp-hosted-slim` 上，该项无效。同一节点上的 Pod 间流量不经过隧道，保持未加密。ESP 开销会降低有效 MTU，导致东西向吞吐量下降、延迟上升（高带宽流量尤为明显）。在运行中的集群上开启该项会触发 CNI 组件滚动更新。此功能是对对外暴露端点 TLS 的补充，而非替代：不涉及外部客户端或租户证书。 |

#### 套件（Bundles）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `bundles.system.enabled` | `false` | 启用 system 套件。由 Operator 根据 `spec.variant` 管理。 |
| `bundles.system.variant` | `"isp-full"` | system 套件变体。可选项：`isp-full`、`isp-full-generic`、`isp-hosted`、`isp-slim`、`isp-slim-generic`、`isp-hosted-slim`。由 Operator 根据 `spec.variant` 管理。 |
| `bundles.iaas.enabled` | `false` | 启用 IaaS 套件。由 Operator 根据 `spec.variant` 管理。 |
| `bundles.paas.enabled` | `false` | 启用 PaaS 套件。由 Operator 根据 `spec.variant` 管理。 |
| `bundles.naas.enabled` | `false` | 启用 NaaS 套件。由 Operator 根据 `spec.variant` 管理。 |
| `bundles.enabledPackages` | `[]` | 要纳入安装的可选套件组件列表。详见[“启用与禁用组件”][enable-disable]。 |
| `bundles.disabledPackages` | `[]` | 要排除出安装的套件组件列表。详见[“启用与禁用组件”][enable-disable]。 |

#### 认证（Authentication）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `authentication.oidc.enabled` | `false` | 在 Cozystack 中启用 [OIDC][oidc] 功能。 |
| `authentication.oidc.insecureSkipVerify` | `false` | 跳过对 OIDC 提供程序的 TLS 证书校验。 |
| `authentication.oidc.keycloakExtraRedirectUri` | `""` | Keycloak OIDC 客户端的额外重定向 URI。 |
| `authentication.oidc.realmName` | `"cozy"` | 存放 Cozystack 客户端和集群管理员角色的 Keycloak 领域（realm）名称。`keycloak-configure` 会以此名称创建领域，控制台、linstor-gui、生成的 kubeconfig 以及派生的 `keycloakInternalUrl` 均指向 `/realms/<realmName>`。管理集群 API 服务器的 OIDC 签发者在该 Package 之外通过 talm 的 `oidcIssuerUrl` 配置，必须指定相同的领域名称，否则此处签发的令牌将被拒绝。该值必须是以字母或数字开头的带引号字符串，仅含字母、数字、`.`、`_` 和 `-`，且禁止设为 `master`（该领域保留给 Keycloak 超级管理员）；其他任何值均会导致平台渲染失败。请仅在安装时设置。在运行中的集群上修改此项不会重命名现有领域，而是会以新名称创建一个全新的空领域，原领域中的所有账户、会话和客户端都会被遗留。 |
| `authentication.oidc.keycloakInternalUrl` | `null` | 用于后端到 Keycloak 后端请求的内部 URL。控制台的 oauth2-proxy 会跳过 OIDC 发现，并将 token、JWKS、userinfo 和 logout 请求发往此 URL，而浏览器重定向仍使用外部 URL。留空（未设置）时，将基于 `realmName` 自动推导为 `http://keycloak-http.cozy-keycloak.svc:8080/realms/<realmName>`。设为空字符串 `""` 会恢复针对外部签发者的完整 OIDC 发现。其他任何值都会按原样使用，因此显式指定的 URL 必须与 `realmName` 中的领域名称一致。 |

#### Gateway

平台级 Gateway API 集成。仅对通过 `tenant.spec.gateway: true` 显式启用的租户（通常是 `tenant-root` 以及任何需要独立 LB IP、自定义根域名或独立 ACME 账户的租户）才会实际创建按租户隔离的 Gateway。租户树中的其他所有租户都会通过最近一个拥有 Gateway 的祖先租户的 Gateway 发布流量——与 `_namespace.ingress` 继承机制形态一致。完整架构与迁移路径请参阅 [Gateway API 指南](/docs/v1.7/networking/gateway-api/)。

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `gateway.enabled` | `false` | 在整个平台启用 Gateway API 支持。设为 `true` 时，cert-manager 的 `ClusterIssuer` 会使用挂载到发布租户 Gateway 上的 `http01.gatewayHTTPRoute` 验证器，且对外暴露的服务（`dashboard`、`keycloak`、`grafana`、`alerta`、`harbor`、`bucket`、`cozystack-api`、`vm-exportproxy`、`cdi-uploadproxy`）会渲染为 `HTTPRoute`/`TLSRoute` 而非 `Ingress`。实际创建租户 Gateway 仍需所属租户设置 `tenant.spec.gateway: true`。 |
| `gateway.http2` | `true` | 在内置 Cilium 数据平面提供的所有 Gateway API 监听器上通过 TLS ALPN 通告 HTTP/2（依次为 `h2`、`http/1.1`）。浏览器仅通过 ALPN 协商 HTTP/2，因此关闭此项后所有客户端都会静默回退到 HTTP/1.1——Gateway 之前的 ingress-nginx 路径开箱即通告 `h2`，故此处默认开启。仅影响客户端↔网关这一跳：除非 `Service` 按 [GEP-1911](https://gateway-api.sigs.k8s.io/geps/gep-1911/) 在端口上声明 `appProtocol: kubernetes.io/h2c`（该后端协议支持会随 ALPN 一并开启），否则网关↔后端连接仍保持 HTTP/1.1。此项映射到 Cilium 的集群级 `enable-gateway-api-alpn` agent 设置，因此同时覆盖根 Gateway 和所有租户 Gateway，不支持按单个 Gateway 细分；仅在 Cozystack 管理 Cilium 的套件（`isp-full`、`isp-full-generic`、`isp-slim`、`isp-slim-generic`）上生效。切换此开关会在下次平台升级时触发 `cilium` DaemonSet 滚动更新，影响面与其他 Cilium 配置变更相同。 |
| `gateway.className` | `"cilium"` | 除非租户通过 `tenant.spec.gatewayClass` 另行指定，否则所有租户 Gateway 默认使用的 `GatewayClass`。不会对照集群已安装的类校验该名称——如果指定了无控制器认领的名称，创建的 `Gateway` 将永远不会被编程，在 `TenantGateway` 上表现为 `Ready=False`（原因为 `GatewayNotAccepted`）。如果仍有租户显式指定旧的默认类而直接更改此项，会导致该租户的 gateway 发布失败（因为租户可选集合基于**当前**默认值构建）；请先将旧类加入 `gateway.tenantSelectableClasses`。 |
| `gateway.tenantSelectableClasses` | `[]` | 租户可通过 `tenant.spec.gatewayClass` 为自有 Gateway 额外选择的 `GatewayClass` 名称列表。租户允许指定的集合是该列表加上当前的 `gateway.className`，因此租户始终可以显式指定默认类；指定除此之外的任何名称都会导致该租户自身的 gateway 发布在渲染时失败（报错列出该类与允许集合），且不影响其他租户。留空表示租户只能使用默认类。设立此白名单是因为 `Tenant` 可由租户修改，而 `GatewayClass` 是集群级资源。 |
| `gateway.edgeTerminatedClasses` | `[]` | 由上游提供程序在 Gateway 之前终止 TLS 的 `GatewayClass` 名称列表。列入此表是将租户置入 `edge` 证书模式的唯一途径：该模式仅渲染 80 端口监听器，且不签发任何 `Issuer` 或 `Certificate`；其优先级高于 `publishing.certificates.wildcardSecretName` 和验证器配置。平台不会校验此声明——如果列入了一个上游**并未**终止 TLS 的类，其 Gateway 将通过纯 HTTP 对外提供所有应用主机名，且无重定向也无证书。将 `gateway.className` 设为该列表中的类也会将发布租户置于该模式，从而取消发布所有原本启用的 TLS 透传端点（Kubernetes API、虚拟机导出、CDI 上传——它们仅在 `gateway.enabled` 开启且名称在 `publishing.exposedServices` 中时渲染 `TLSRoute`）。渲染时不会报错也不会有任何提示：控制器在此模式下既不写入也不移除路由状态条件，因此孤立的 `TLSRoute` 可能仍显示此前模式遗留的 `Accepted=True`。 |
| `gateway.attachedNamespaces` | （见下文） | 允许其 `HTTPRoute` / `TLSRoute` 资源通过所属租户 Gateway 发布的命名空间列表。控制器会为列表中每个命名空间打上 `namespace.cozystack.io/gateway = <owner>` 标签，使其路由符合 HTTPS 和 TLS 透传监听器的 `allowedRoutes` 标签选择器。80 端口的 HTTP 监听器使用另一套更窄的白名单（仅限 `<owner-tenant-ns>` 和 `cozy-cert-manager`），不会接纳来自 `attachedNamespaces` 的路由——但边缘终止（edge-terminated）类除外，后者不渲染 HTTPS 或透传监听器，而是将其 80 端口监听器放宽至相同的选择器，因此来自 `attachedNamespaces` 的路由会绑定到 80 端口。发布租户自身的命名空间及其后代命名空间通过 tenant Chart 写入的相同标签获得准入。租户（Tenant）命名空间（`tenant-*`）也可以列入其中，它们会与 `cozy-*` 系统命名空间一起获得网关挂载标签。由于 Kubernetes API 的 `TLSRoute` 与 `kubernetes` Service 同位于 `default` 命名空间，因此默认包含 `default`。 |

默认的 `gateway.attachedNamespaces`：

```yaml
gateway:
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

#### 调度（Scheduling）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `scheduling.globalAppTopologySpreadConstraints` | `""` | 应用于所有托管应用的全局 Pod 拓扑分布约束。 |

#### 监控（Monitoring）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `monitoring.rootEnabled` | `true` | 根租户是否托管平台指标与日志栈，即 `Tenant/root` 是否设置了 `spec.monitoring: true`。设为 `true` 时，平台会在 `cozy-monitoring` 中创建 `ExternalName` Service，将指标和日志重定向到 `tenant-root`。此值不会自动修改根 Tenant 上的 `spec.monitoring`，请将其设置为与根 Tenant 保持一致。如果此处为 `true` 而根租户禁用了监控，重定向将指向无效目标，fluent-bit 会静默丢弃日志。默认 `true` 保留了始终创建的既有行为；精简变体（`isp-slim`、`isp-slim-generic`、`isp-hosted-slim`）默认为 `false`。 |
| `monitoring.tracingCentralTenantBytesPerSecond` | `0` | 使用共享集中式链路追踪的每个租户向 `tenant-root` 托管的追踪存储写入数据的速率上限（单位：字节/秒，按未压缩且采样前计算）。各租户的收集器会拒绝超限数据：OTLP/HTTP 发送端会收到 `429` 并重试，而 OTLP/gRPC 发送端会收到 `RESOURCE_EXHAUSTED` 并丢弃 span，因此集中式租户应通过 HTTP 导出。超过 3 MiB 的 OTLP/HTTP 请求会收到 `400` 且不会重试。设为 `0` 保持默认值（约 97 KiB/s），在此速率下单个租户在 VictoriaTraces 固定保留的两天内不会填满默认 10Gi 存储的磁盘上限；若扩容了存储，需同步调高此速率。该值必须为每秒字节数的整数或纯十进制数字字符串，上限为 `1099511627776`（1 TiB/s）；其他格式（如 `"1Mi"` 或 `1.5`）会导致平台渲染失败。每个收集器 Pod 启动时拥有满额令牌桶，因此启动初期最多允许突发超过速率 5 MiB（或该 Pod 分摊到的 1 秒额度，取较大者）。该速率针对单个租户限流，而非所有租户总和。由于该项通过所有租户共享读取的 `cozystack-values` Secret 下发，修改此值会触发所有租户中的所有发布升级一次。 |

#### 备份存储（Backup storage）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `backupStorage` | `{}` | 平台管理的 `cozy-default` BackupClass 所用的 S3 坐标配置。整个配置块会转发至 `backupstrategy-controller` 组件并与该 Chart 的默认值深度合并；支持的键包括 `provisionBucket`、`bucketName`、`endpoint`、`region`、`forcePathStyle`、`systemSecretName` 和 `systemNamespaces`。逐项参考请参阅[备份类](/docs/v1.7/operations/services/backup-classes/)。 |
| `backupStrategyController` | `{}` | 覆盖平台内置的备份策略对象，原样作为 `backupStrategyController` values 转发至 `backupstrategy-controller` 组件。最常需要调整的是 `redisBackupResources`，即 Redis 策略所运行 Pod 的资源请求与限制。恢复端会将整个数据集加载到内存并写入临时存储，因此大型 Redis 实例需要比默认值（面向中小型实例）更大的内存与 `ephemeral-storage`。由于 `cozy-default-redis` 策略由 Helm 管理，直接编辑会在升级时被还原，请在此处调高资源配置。留空则不转发任何内容。 |

在 `spec.components.platform.values` 下的配置示例：

```yaml
backupStrategyController:
  redisBackupResources:
    requests:
      memory: 2Gi
      ephemeral-storage: 8Gi
    limits:
      memory: 4Gi
      ephemeral-storage: 16Gi
```

#### 品牌定制（Branding）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `branding` | `{}` | UI 品牌定制配置对象。可用字段及用法请参阅[白标定制](/docs/v1.7/operations/configuration/white-labeling/)指南。各独立字段（如 `titleText`、`logoSvg`）未指定时均有各自的默认值。 |

#### 镜像仓库（Registries）

容器镜像仓库镜像源（mirror）配置，允许将镜像拉取流量路由至本地镜像源。

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `registries.mirrors` | `{}` | 镜像仓库主机名到镜像源端点的映射。每个条目将一个镜像仓库（如 `docker.io`）映射到一组镜像源端点列表。 |
| `registries.config` | `{}` | 按端点区分的配置，例如 TLS 设置。 |

示例：

```yaml
registries:
  mirrors:
    docker.io:
      endpoints:
        - http://10.0.0.1:8082
    ghcr.io:
      endpoints:
        - http://10.0.0.1:8083
  config:
    "10.0.0.1:8082":
      tls:
        insecureSkipVerify: true
```

#### 资源（Resources）

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `resources.cpuAllocationRatio` | `10` | CPU 分配比例：每 1 vCPU 请求 `1/cpuAllocationRatio` 核 CPU。详细说明与示例请参阅[资源管理][Resource Management]。 |
| `resources.memoryAllocationRatio` | `1` | 内存分配比例：每单位配置内存请求 `1/memoryAllocationRatio` 内存。 |
| `resources.ephemeralStorageAllocationRatio` | `40` | 临时存储分配比例：每单位配置存储请求 `1/ephemeralStorageAllocationRatio` 临时存储。 |

#### KubeVirt

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `kubevirt.disabledFeatureGates` | `[]` | 在平台自身已禁用的特性门控（`Template`、`ExternalNetResourceInjection`，以及在低于 1.35 的 Kubernetes 上的 `ImageVolume`）之外额外关闭的 KubeVirt 特性门控。KubeVirt 默认启用所有 Beta 门控；当集群无法支持某个门控时（例如容器运行时不支持镜像卷时的 `ImageVolume`），可将其列入此处。平台强制启用的门控无法在此关闭：渲染会中止并指出冲突门控。 |
| `kubevirt.migrations` | `{}` | 转发至 KubeVirt CR 上 `spec.configuration.migrations` 的集群级迁移设置。请通过平台 Package 设置，以便纳入渲染配置。为空或 `null` 的映射将保留 KubeVirt 默认配置。 |

在 `spec.components.platform.values` 下的配置示例：

```yaml
kubevirt:
  migrations:
    bandwidthPerMigration: 625M
    parallelMigrationsPerCluster: 2
    parallelOutboundMigrationsPerNode: 1
```

`bandwidthPerMigration` 是以字节/秒为单位的数量：`625M` 表示单次迁移 625,000,000 字节/秒（5 Gbit/s）。本示例允许整个集群最多同时执行 2 次迁移、单个节点最多同时执行 1 次迁出。

#### Kubernetes 工作节点镜像

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `kubernetesWorkerImage` | `{}` | 可选包 `cozystack.kubernetes-worker-image` 的配置值，原样转发至该组件。该包在 `cozy-public` 命名空间中以 DataVolume 形式维护一份黄金 Talos 工作节点操作系统镜像目录；设置了 `osImage.builtin` 的 `KubernetesNodes` 节点池会直接从存储级克隆启动工作节点，而无需每个工作节点各自从 Talos Image Factory 导入镜像。该包为可选启用：请将 `cozystack.kubernetes-worker-image` 添加到 `bundles.enabledPackages`，仅设置此键不会启用该包。留空则不转发任何内容并保持 Chart 默认值。 |

该包接受的键如下：

| 键 | 默认值 | 说明 |
| --- | --- | --- |
| `imageFactoryURL` | `"https://factory.talos.dev"` | 导入黄金镜像所用的 Talos Image Factory 基础 URL（末尾不带斜杠）。在离线或受速率限制的集群上可指向内部地址。 |
| `storageClass` | `"replicated"` | 黄金镜像使用的 StorageClass。由于 CDI 无法跨 StorageClass 克隆，此项必须与克隆它的工作节点磁盘的 StorageClass 一致；存储类不匹配的节点池会渲染失败。请使用可从任意节点访问卷的存储类（通常是多副本 DRBD 类）：不支持在节点本地类上克隆。 |
| `storage` | `"6Gi"` | 每个黄金镜像的容量。必须不小于导入镜像的实际大小，且不大于克隆它的最小工作节点磁盘容量。 |
| `images` | 单一条目 | 镜像目录，包含带有 `schematicID`、`version` 以及可选的独立 `imageFactoryURL`、`storage` 和 `storageClass` 的条目列表。每个条目都会生成一个名为 `talos-worker-<schematicID>-<version>` 的黄金镜像。 |

在此设置的列表会替换而非追加内置的 `images` 列表。如果某个节点池引用了不在 `images` 中的 `(schematicID, version)` 组合，或对应的黄金镜像导入失败，节点池会渲染失败而不会回退到 HTTP 导入，因此请先添加条目再让节点池引用它。一旦黄金镜像创建完成，对应条目即实质上不可变：无法原地修改其容量、存储类或源 URL，如需变更其中任一项，请将其作为新条目添加并将节点池迁移过去。移除某个条目只会停止管理对应的黄金镜像，而不会将其删除。

在 `spec.components.platform.values` 下的配置示例：

```yaml
bundles:
  enabledPackages:
    - cozystack.kubernetes-worker-image
kubernetesWorkerImage:
  imageFactoryURL: "https://factory.internal.example.org"
  images:
    - schematicID: "<schematicID>"
      version: "<talos version>"
```

#### 内部字段

这些字段由 Cozystack Operator 自动管理，不应手动修改。

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `sourceRef.kind` | `"OCIRepository"` | 平台 Package 的源引用类型。 |
| `sourceRef.name` | `"cozystack-platform"` | 平台 Package 的源引用名称。 |
| `sourceRef.namespace` | `"cozy-system"` | 平台 Package 的源引用命名空间。 |
| `sourceRef.path` | `"/"` | 平台 Package 的源引用路径。 |
| `migrations.enabled` | `false` | 是否启用平台迁移。 |
| `migrations.image` | — | 用于执行平台迁移的容器镜像。 |
| `migrations.targetVersion` | — | 目标迁移版本号。 |

[enable-disable]: /docs/v1.7/operations/configuration/components/#enabling-and-disabling-components
[overwrite-parameters]: /docs/v1.7/operations/configuration/components/#overwriting-component-parameters
[Resource Management]: /docs/v1.7/guides/resource-management/#cpu-allocation-ratio
[oidc]: /docs/v1.7/operations/oidc/
[telemetry]: /docs/v1.7/operations/configuration/telemetry/
[kube-ovn]: https://kubeovn.github.io/docs/en/guide/subnet/#join-subnet
