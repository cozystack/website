---
title: Cozystack 变体：概览与对比
linkTitle: 变体
description: Cozystack 变体参考：组成、配置与对比。
weight: 20
aliases:
- /docs/v1.7/guides/bundles
- /docs/v1.7/operations/bundles/
- /docs/v1.7/operations/bundles/isp-full
- /docs/v1.7/operations/bundles/isp-hosted
- /docs/v1.7/operations/bundles/paas-full
- /docs/v1.7/operations/bundles/paas-hosted
- /docs/v1.7/operations/bundles/distro-full
- /docs/v1.7/operations/bundles/distro-hosted
- /docs/v1.7/install/cozystack/bundles
- /docs/v1.7/operations/configuration/bundles
source_digest: sha256:5b793092277f09d2b44ea33fc26b28174f36391e5ac934a822bc29033094d263
l10n: mt
translation_review: auto-reviewed
---

## 简介

**变体（Variants）** 是 Cozystack 的预定义配置，用于决定启用哪些套件（bundles）与组件。
每个变体都经过测试、版本化管理，并保证作为整体协同工作。
它们能够简化安装过程、降低错误配置的风险，并帮助你轻松为部署选择合适的功能集。

本指南面向计划在不同环境中部署 Cozystack 的基础设施工程师、DevOps 团队和平台架构师。
文中介绍了 Cozystack 变体如何帮助按需定制安装——无论你是构建功能完备的平台即服务（PaaS），还是需要对已安装的包进行完全手动控制。


## 变体概览

| 组件                           | [default]              | [isp-full]             | [isp-full-generic]     | [isp-hosted]           | [isp-slim]             | [isp-slim-generic]     | [isp-hosted-slim]      |
|:-------------------------------|:-----------------------|:-----------------------|:-----------------------|:-----------------------|:-----------------------|:-----------------------|:-----------------------|
| [托管 Kubernetes][k8s]         |                        | ✔                      | ✔                      |                        |                        |                        |                        |
| [托管应用][apps]               |                        | ✔                      | ✔                      | ✔                      | 可选启用               | 可选启用               | 可选启用               |
| [虚拟机][vm]                   |                        | ✔                      | ✔                      |                        |                        |                        |                        |
| Cozystack 控制台（UI）         |                        | ✔                      | ✔                      | ✔                      | ✔                      | ✔                      | ✔                      |
| [Cozystack API][api]           |                        | ✔                      | ✔                      | ✔                      | ✔                      | ✔                      | ✔                      |
| [Kubernetes Operators]         |                        | ✔                      | ✔                      | ✔                      | 可选启用               | 可选启用               | 可选启用               |
| [监控子系统][monitoring subsystem] |                    | ✔                      | ✔                      | ✔                      | 可选启用               | 可选启用               | 可选启用               |
| 备份                           |                        | ✔                      | ✔                      | ✔                      | 可选启用               | 可选启用               | 可选启用               |
| 存储子系统                     |                        | [LINSTOR]              | [LINSTOR]              |                        | [LINSTOR]              | [LINSTOR]              |                        |
| 网络子系统                     |                        | [Kube-OVN] + [Cilium]  | [Kube-OVN] + [Cilium]  |                        | [Cilium]               | [Cilium]               |                        |
| 虚拟化子系统                   |                        | [KubeVirt]             | [KubeVirt]             |                        |                        |                        |                        |
| 操作系统与 [Kubernetes] 子系统 |                        | [Talos Linux]          |                        |                        | [Talos Linux]          |                        |                        |

[apps]: /docs/v1.7/applications/
[vm]: /docs/v1.7/virtualization/
[k8s]: /docs/v1.7/kubernetes/
[api]: /docs/v1.7/cozystack-api/
[monitoring subsystem]: /docs/v1.7/guides/platform-stack/#observability
[linstor]: /docs/v1.7/guides/platform-stack/#storage-and-backup
[kube-ovn]: /docs/v1.7/guides/platform-stack/#networking
[cilium]: /docs/v1.7/guides/platform-stack/#networking
[kubevirt]: /docs/v1.7/guides/platform-stack/#cluster-provisioning-and-virtualization
[talos linux]: /docs/v1.7/guides/platform-stack/#operating-system-and-kubernetes-runtime
[kubernetes]: /docs/v1.7/guides/platform-stack/#operating-system-and-kubernetes-runtime
[kubernetes operators]: https://github.com/cozystack/cozystack/blob/main/packages/core/platform/templates/bundles/paas.yaml

[default]: /docs/v1.7/operations/configuration/variants/#default
[isp-full]: /docs/v1.7/operations/configuration/variants/#isp-full
[isp-full-generic]: /docs/v1.7/operations/configuration/variants/#isp-full-generic
[isp-hosted]: /docs/v1.7/operations/configuration/variants/#isp-hosted
[isp-slim]: /docs/v1.7/operations/configuration/variants/#isp-slim
[isp-slim-generic]: /docs/v1.7/operations/configuration/variants/#isp-slim-generic
[isp-hosted-slim]: /docs/v1.7/operations/configuration/variants/#isp-hosted-slim


## 选择合适的变体

不同变体组合了不同层级的套件以契合特定需求。
部分变体面向全功能平台场景，另一些则针对云托管工作负载或完全手动管理包的场景。

### `default` {#default}

`default` 是最小化变体，仅提供一组 PackageSource（包仓库引用）。
不预配置任何套件或组件——所有包均通过 [cozypkg](https://github.com/cozystack/cozystack/tree/main/cmd/cozypkg) 手动管理。
当你需要完全自主控制安装和配置哪些包时，请选择此变体。
这也是[构建自有平台（BYOP）](/docs/v1.7/install/cozystack/kubernetes-distribution/)工作流所使用的变体。

配置示例：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: default
```

### `isp-full` {#isp-full}

`isp-full` 是专为 Talos Linux 设计的全功能 PaaS 与 IaaS 变体。
它包含所有套件，提供完整的 Cozystack 组件集，带来全面的 PaaS 体验。
部分上层组件为可选项，可在安装期间排除。

`isp-full` 适用于安装在裸金属服务器或虚拟机上。

配置示例：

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
        networking:
          podCIDR: "10.244.0.0/16"
          podGateway: "10.244.0.1"
          serviceCIDR: "10.96.0.0/16"
          joinCIDR: "100.64.0.0/16"
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://192.168.100.10:6443"
          exposedServices:
            - api
            - dashboard
            - cdi-uploadproxy
            - vm-exportproxy
```

### `isp-full-generic` {#isp-full-generic}

`isp-full-generic` 提供与 `isp-full` 相同的全功能 PaaS 与 IaaS 体验，但面向通用 Kubernetes 发行版（如 k3s、kubeadm 或 RKE2）。
当你希望获得完整 Cozystack 功能集而不依赖 Talos Linux 时，请选择此变体。

详细安装说明请参阅[通用 Kubernetes 指南](/docs/v1.7/install/kubernetes/generic/)。

配置示例：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full-generic
  components:
    platform:
      values:
        networking:
          podCIDR: "10.244.0.0/16"
          podGateway: "10.244.0.1"
          serviceCIDR: "10.96.0.0/16"
          joinCIDR: "100.64.0.0/16"
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://192.168.100.10:6443"
          exposedServices:
            - api
            - dashboard
            - cdi-uploadproxy
            - vm-exportproxy
```

### `isp-hosted` {#isp-hosted}

Cozystack 可以作为平台即服务（PaaS）安装在现有的托管 Kubernetes 集群（通常由云厂商提供）之上。
`isp-hosted` 变体正是为此场景打造，可配合 [kind](https://kind.sigs.k8s.io/) 以及任何云端 Kubernetes 集群使用。

`isp-hosted` 包含 PaaS 和 NaaS 套件，提供 Cozystack API 与控制台、托管应用及租户 Kubernetes 集群。
它不包含 CNI 插件、虚拟化或存储组件。

用于部署 Cozystack 的 Kubernetes 集群必须满足以下要求：

-   部分 Kubernetes 组件的监听地址必须从 `localhost` 更改为可路由地址。
-   Kubernetes API 服务器必须在 `localhost` 上可达。

配置示例：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-hosted
  components:
    platform:
      values:
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://192.168.100.10:6443"
          exposedServices:
            - api
            - dashboard
```

### `isp-slim` {#isp-slim}

`isp-slim` 是面向 Talos Linux 的 `isp-full` 精简版本，适用于 arm64 集群、实验室和边缘站点等小型部署。它仅安装基础平台：Cilium 网络、LINSTOR 存储、Cozystack API 与控制台、租户、Ingress 及 Gateway API。其余一切（包括托管应用及其 Operator、监控和备份）均为可选启用（若开启 `authentication.oidc.enabled`，则会一并安装 Keycloak、`cozystack.keycloak-operator` 和 `cozystack.postgres-operator`）：只需将所需包添加到 `bundles.enabledPackages` 即可（参见[在精简变体上启用组件](#enabling-components-on-slim-variants)）。

精简变体不支持虚拟化和托管 Kubernetes：启用 `iaas` 套件会导致渲染失败。如需这些功能，请使用 `isp-full` 或 `isp-full-generic`。

网络仅运行 Cilium 而不含 Kube-OVN，因此不会使用 `networking.podCIDR`、`networking.podGateway`、`networking.serviceCIDR` 和 `networking.joinCIDR`：Pod 直接从 Kubernetes 分配给各节点的 Pod CIDR 获取地址。`isp-slim` 和 `isp-slim-generic` 不支持 `networking.encryption.enabled`，启用会导致渲染失败。

默认不安装 MetalLB。`LoadBalancer` Service 从 Cilium 获取地址，请创建一个地址池和 L2 通告策略，例如：

```yaml
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata:
  name: default
spec:
  blocks:
    - start: 192.0.2.10
      stop: 192.0.2.20
---
apiVersion: cilium.io/v2alpha1
kind: CiliumL2AnnouncementPolicy
metadata:
  name: default
spec:
  loadBalancerIPs: true
```

设置 `publishing.externalIPs` 后，主机 Ingress 根本不需要负载均衡器，但 Gateway 仍会创建 `LoadBalancer` Service 并需要上述地址池。MetalLB 仍可作为可选包 `cozystack.metallb` 启用。

配置示例：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-slim
  components:
    platform:
      values:
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://192.168.100.10:6443"
          exposedServices:
            - api
            - dashboard
```

### `isp-slim-generic` {#isp-slim-generic}

`isp-slim-generic` 是与 `isp-slim` 相同的精简平台，同样采用纯 Cilium 网络，适用于 k3s、kubeadm 或 RKE2 等通用 Kubernetes 发行版。节点要求与 `isp-full-generic` 一致；请参阅[通用 Kubernetes 指南](/docs/v1.7/install/kubernetes/generic/)，并在平台 Package 中设置 `variant: isp-slim-generic`。

### `isp-hosted-slim` {#isp-hosted-slim}

`isp-hosted-slim` 是 `isp-hosted` 的精简版本：由宿主机集群提供 CNI 和存储，Cozystack 仅安装 API、控制台、租户、Ingress 与 Gateway API。集群要求与 `isp-hosted` 一致。与其他精简变体一样，托管应用均为可选启用。

### 在精简变体上启用组件 {#enabling-components-on-slim-variants}

在精简变体上，只有列在平台 Package 的 `bundles.enabledPackages` 中的包才会被安装。包不会自动拉取其依赖：请将下表对应行中的所有包全部列出，否则 Package 会停留在 `DependenciesNotReady` 状态。

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-slim
  components:
    platform:
      values:
        bundles:
          enabledPackages:
            - cozystack.postgres-operator
            - cozystack.postgres-application
```

| 组件 | 需添加到 `bundles.enabledPackages` 的包 |
| --- | --- |
| 托管应用（例如 PostgreSQL） | 应用包及其 Operator：`cozystack.postgres-application`、`cozystack.postgres-operator`。同样模式适用于 MariaDB、Kafka、ClickHouse、FoundationDB、RabbitMQ、Redis、MongoDB 和 OpenSearch。Valkey 使用 `cozystack.redis-operator`；Harbor 还需要 `cozystack.postgres-operator`、`cozystack.redis-operator` 和 `cozystack.seaweedfs-application`，且所属租户必须启用 SeaweedFS 以提供镜像仓库存储桶。NATS、OpenBao、Qdrant、`cozystack.tcp-balancer-application` 和 `cozystack.vpn-application` 无需 Operator。 |
| 监控 | `cozystack.monitoring-application`、`cozystack.grafana-operator`、`cozystack.postgres-operator`、`cozystack.monitoring-agents`、`cozystack.metrics-server`、`cozystack.vertical-pod-autoscaler`。同时在平台 values 中设置 `monitoring.rootEnabled: true`，并在根 Tenant 上设置 `spec.monitoring: true`。 |
| 租户用 etcd | `cozystack.etcd-application`、`cozystack.etcd-operator`、`cozystack.vertical-pod-autoscaler` |
| SeaweedFS 与存储桶 | `cozystack.seaweedfs-application`、`cozystack.bucket-application` |
| 备份 | `cozystack.backupstrategy-controller`、`cozystack.backup-controller`、`cozystack.velero`、`cozystack.bucket-application`、`cozystack.monitoring-agents`、`cozystack.metrics-server`、`cozystack.vertical-pod-autoscaler`。默认备份存储桶位于根 Tenant 中，因此还需添加 `cozystack.seaweedfs-application` 并在根 Tenant 上设置 `spec.seaweedfs: true`。 |
| 指标 API（`kubectl top`、HPA） | `cozystack.metrics-server` |
| Multus | `cozystack.multus`。在 `isp-hosted-slim` 上不可用。 |
| MetalLB | `cozystack.metallb`。在 `isp-hosted-slim` 上不可用。 |

精简变体仅面向全新安装。切勿将正在运行的 `isp-full` 或 `isp-full-generic` 集群切换为精简变体：网络 Package 会从 Kube-OVN 加 Cilium 变为纯 Cilium，Kube-OVN 会被移除，导致运行中的 Pod 断网。其他平台组件仍会保留（其 Package 带有 `helm.sh/resource-policy: keep`），因此这种切换并不会缩小集群规模。

## 延伸阅读

有关各变体的完整配置选项列表，请参阅[配置参考](/docs/v1.7/operations/configuration/)。

如需查看完整组件列表以及如何启用和禁用组件，请参阅[组件参考](/docs/v1.7/operations/configuration/components/)。

要部署所选变体，请参考 [Cozystack 安装指南](/docs/v1.7/install/cozystack/)或[特定提供商指南](/docs/v1.7/install/providers/)。
不过，如果这是你首次安装 Cozystack，建议先使用 `isp-full` 变体并跟随 [Cozystack 教程](/docs/v1.7/getting-started/)上手。
