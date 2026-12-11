---
title: 通过 external-dns 发布 Kubernetes API 端点
linkTitle: Kubernetes API DNS 发布
description: 借助内置的 kuberture 组件，将 default/kubernetes EndpointSlice 转换为带注解的无头 Service，使 external-dns 能够将 Kubernetes API 端点发布至 DNS。
weight: 26
source_digest: sha256:9595b14ad01cd18fd3f4570a56bc10a07cacda2f0606f80813e569f3e6a17839
l10n: mt
translation_review: auto-reviewed
---

## 本文内容

本文介绍如何使用 `external-dns` 将集群自身的 Kubernetes API 端点发布为 DNS 记录、为何看似直接的方案（让 `external-dns` 直接读取 `default/kubernetes` EndpointSlice）行不通、Cozystack 内置的桥接组件（`kuberture`，参见 [`lexfrei/kuberture`](https://github.com/lexfrei/kuberture)）、单个 `kuberture` 实例如何同时服务多个 `external-dns` 实例，以及禁用路径。

## 为何 external-dns 无法直接读取 EndpointSlice

`external-dns` 从 Kubernetes 资源源读取 DNS 相关状态，例如 `service`、`ingress`、`gateway-httproute` 等少数几种资源，但**不支持**将 `EndpointSlice` 作为数据源。Kubernetes 在 `default/kubernetes` 维护的控制平面 EndpointSlice 是提供 API 服务的权威实时节点地址列表，也是唯一无需运维人员手工维护标签或选择器即可承载该信息的一等对象。当运维人员希望通过 `external-dns` 将集群的 API 端点发布到公网 DNS（用于 cert-manager `dns01` 验证、内部自动化通过 FQDN 访问 API、多集群服务发现等场景）时，就会立刻遇到这一缺口。

常见的变通方案——手动维护 `ExternalName` 类型的 `Service`、手动维护绑定固定 `Endpoints` 的无头 `Service`，或编写外部脚本轮询 API 并更新记录——都有同一个缺陷：一旦控制平面节点发生增删或 IP 变更，它们就会与实际情况脱节。而 EndpointSlice 本身已经准确追踪着这些状态，`kuberture` 正是用于桥接二者。

## kuberture 的工作原理

`kuberture` 是一个轻量的集群内控制器，负责监听 `EndpointSlice` 并生成带有注解的无头 `Service` 对象。其数据流如下：

```text
EndpointSlice (kubernetes) → kuberture → headless Service(s) with annotations → external-dns → DNS
```

对于运维人员配置的每个输出项，`kuberture` 都会在其自身命名空间（`cozy-kuberture`）中创建一个无头 Service（`spec.clusterIP: None`），并在其上写入三个注解。每个注解键由运维人员提供的 `annotationPrefix` 加上固定后缀组成：

| 完整注解键 | 来源 |
| --- | --- |
| `<annotationPrefix>hostname` | 为该输出配置的域名 |
| `<annotationPrefix>target` | 从 EndpointSlice 或其指向的 Node 解析出的逗号分隔 IP 地址列表 |
| `<annotationPrefix>ttl` | 运维人员提供的 `recordTTL`，省略时回退至控制器默认值 |

使用默认前缀时，这三个键即解析为 `external-dns.alpha.kubernetes.io/hostname`、`external-dns.alpha.kubernetes.io/target` 和 `external-dns.alpha.kubernetes.io/ttl`——正是平台 `external-dns` 开箱即读的键。`external-dns` 读取该 Service 及其注解后即可创建对应的 DNS 记录。该 Service 没有选择器，也不包含手工维护的 Endpoints，仅用于承载供 `external-dns` 消费的注解。

控制器**不会**写入 `EndpointSlice` 或 `Endpoints` 对象（它仅具备 `EndpointSlice` 的只读权限），也**不会**修改上游的 `default/kubernetes` EndpointSlice。它是完全增量式的：在独立命名空间内为每个输出创建一个单独的 Service，对现有集群状态无任何副作用。

## 在宿主层启用

`kuberture` 是可选的系统包，需通过 `bundles.enabledPackages` 按需启用。除为平台 Prometheus 启用 `ServiceMonitor` 外，该包不提供可直接使用的默认输出配置——若 `config.outputs` 为空，部署会快速失败。运维人员必须至少声明一个输出，因为唯一无法由 `kuberture` 自动推断的信息就是需要发布的 DNS 域名。

以下示例配置单个输出，由平台级 `external-dns` 消费：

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
        bundles:
          enabledPackages:
            - cozystack.external-dns
            - cozystack.kuberture
---
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.kuberture
spec:
  variant: default
  components:
    kuberture:
      values:
        kuberture:
          config:
            outputs:
              - name: api
                hostname:
                  - api.k8s.example.com
                serviceName: kuberture-api
                addressSource: endpointslice
                recordTTL: 60
```

此处省略了 `annotationPrefix`，因此控制器使用默认值 `external-dns.alpha.kubernetes.io/`——即平台 `external-dns` 开箱监听的前缀。两个包均启用后，`external-dns` HelmRelease 会发现 `cozy-kuberture` 中的 `kuberture-api` Service，并在已配置的 DNS 提供商中创建 `api.k8s.example.com` 记录。

`cozystack.external-dns` Package 是集群级系统实例（以 `namespaced: false` 运行，监听全集群的 Service）。`cozystack.external-dns-application` 则是租户命名空间级变体，不会发现租户命名空间之外的 Service——在宿主控制平面上，请将 `kuberture` 与 `cozystack.external-dns`（而非 `cozystack.external-dns-application`）配对使用。

## 路由至多个 external-dns 实例

通过为不同输出设置不同的 `annotationPrefix`，单个 `kuberture` 安装可以同时对接任意数量的 `external-dns` 实例。每个 `external-dns` 实例启动时传入 `--annotation-prefix=<your-prefix>/`，使其按该前缀解析所有 `hostname`/`target`/`ttl` 注解键并忽略其他前缀；`kuberture` 则在各个 Service 上打上对应前缀。这正是上游文档描述的[水平分割 DNS（Split Horizon DNS）模式](https://kubernetes-sigs.github.io/external-dns/v0.20.0/docs/advanced/split-horizon/)——它不同于 `--annotation-filter`，后者是用于筛选实例关注*哪些 Service* 的 Kubernetes 标签选择器，而非指定读取哪个前缀的数据。

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.kuberture
spec:
  variant: default
  components:
    kuberture:
      values:
        kuberture:
          config:
            outputs:
              - name: public
                hostname:
                  - api.k8s.example.com
                serviceName: kuberture-public
                addressSource: endpointslice
              - name: internal
                hostname:
                  - api-internal.k8s.example.internal
                annotationPrefix: internal-dns.example.com/
                serviceName: kuberture-internal
                addressSource: endpointslice
                recordTTL: 300
```

这会在 `cozy-kuberture` 中渲染出两个无头 Service：

- `kuberture-public` 带有默认的 `external-dns.alpha.kubernetes.io/*` 注解，由平台 `external-dns` 消费。
- `kuberture-internal` 带有 `internal-dns.example.com/*` 注解，对平台 `external-dns`（仅读取默认前缀）不可见。以 `--annotation-prefix=internal-dns.example.com/` 启动的第二个 `external-dns` 实例会消费它：该前缀参数指示实例在 `internal-dns.example.com/*` 下查找 `hostname`/`target`/`ttl`，因此它能看到 `kuberture-internal` 而看不到 `kuberture-public`。

每个 Service **仅**携带自身前缀的注解，输出之间不存在交叉污染。

`annotationPrefix` 接受两种形式：省略该字段以继承控制器默认值 `external-dns.alpha.kubernetes.io/`，或将其设为以 `/` 结尾的非空字符串。chart 的 values schema 会拒绝空字符串 `""`，省略该字段是回退至默认前缀的唯一方式。

## 地址解析策略

`addressSource` 决定每个输出从何处获取目标 IP：

| `addressSource` | `kuberture` 发布的内容 |
| --- | --- |
| `endpointslice`（默认） | 原样使用 `default/kubernetes` EndpointSlice 中列出的地址。适用于 EndpointSlice 中的 IP 即为你希望发布到 DNS 的地址的场景。 |
| `node-internal` | 承载 EndpointSlice 端点的各个 Node 的 `InternalIP`。适用于 EndpointSlice 携带 Pod 网络 IP、但需要 external-dns 发布节点内网地址的场景。 |
| `node-external` | 各个 Node 的 `ExternalIP`。适用于云托管集群中 Node 的公网地址位于与 API 监听网卡不同接口的场景。 |
| `node-public` | 通过公网 IP 发现钩子（依云服务商而异）查询到的节点公网 IP。 |

`addressType`（`IPv4` / `IPv6`）用于进一步过滤解析结果，默认为 `IPv4`。

## 禁用路径

将 `cozystack.kuberture` 从 `bundles.enabledPackages` 中移除后，平台 Helm chart 将停止渲染该 `Package` CR。与所有可选系统包一样，已存在的 `Package` CR **不会**被自动删除：平台辅助模板会为每个渲染的 Package 打上 `helm.sh/resource-policy: keep` 注解，因此 Helm/Flux 在停止渲染后会将其保留在集群中。要彻底移除 `kuberture`，请执行：

```bash
kubectl delete package.cozystack.io cozystack.kuberture
```

级联删除会移除 `cozy-kuberture` 中的 HelmRelease，进而删除 Deployment、运维人员配置的输出 Service，并最终清理命名空间。此前基于这些 Service 发布的 `external-dns` 记录遵循 `external-dns` 自身的删除策略（Cozystack 默认为 `policy: upsert-only`，即删除 Service 时**不会**撤销记录；如需自动清理记录，请提前切换为 `policy: sync`）。

## 供应链说明

该 chart 从 `oci://ghcr.io/lexfrei/kuberture/charts/kuberture` 拉取，控制器镜像从 `ghcr.io/lexfrei/kuberture` 拉取。两者均位于维护者个人命名空间下，刻意未镜像至 `ghcr.io/cozystack/*`。离线环境运维人员必须同时将 chart 和控制器镜像同步至内部仓库，并在 Package values 中覆盖 `kuberture.image.repository`。chart 版本与 OCI 清单摘要锁定在 Cozystack 包的 Makefile 中；控制器镜像标签与镜像摘要锁定在该包的 `values.yaml` 中。两者随上游每个版本同步更新。

有关完整 values 配置项、版本升级流程以及默认关闭 `NetworkPolicy` 的原因，请参阅包内 README：[`packages/system/kuberture/`](https://github.com/cozystack/cozystack/tree/main/packages/system/kuberture)。

## 参见

- [启用与禁用组件](/docs/v1.7/operations/configuration/components/#enabling-and-disabling-components)——本文使用的 `bundles.enabledPackages` / `bundles.disabledPackages` 机制。
- [平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/)——`bundles.enabledPackages` 字段参考。
- [`lexfrei/kuberture`](https://github.com/lexfrei/kuberture)——上游控制器源码与 chart、配置参考及路线图。
- [`packages/system/kuberture/`](https://github.com/cozystack/cozystack/tree/main/packages/system/kuberture)——Cozystack 包：values 适配层、helm-unittest 测试用例、端到端冒烟测试。
