---
title: 常见问题与操作指南
linkTitle: 常见问题 / 指南
description: 包含常见问题解答与高级配置的知识库
weight: 100
aliases:
- /docs/v1.7/faq
- /docs/v1.7/guides/faq
source_digest: sha256:6371d821c66e8cb1cc25df75ad5fa139f7ee91a950ea20423c6ce2edd9a6bbab
l10n: mt
translation_review: auto-reviewed
---

{{% alert title="故障排查" %}}
故障排查建议请参见我们的[故障排查速查表](/docs/v1.7/operations/troubleshooting/)。
{{% /alert %}}


## 部署 Cozystack

<details>
<summary>如何在系统盘上为用户存储分配空间</summary>

部署 Cozystack：[如何在单盘机器上安装 Talos](/docs/v1.7/install/how-to/single-disk/)

</details>
<br>

<details>
<summary>如何启用 KubeSpan</summary>

部署 Cozystack：[如何启用 KubeSpan](/docs/v1.7/install/how-to/kubespan/)

</details>
<br>

<details>
<summary>如何启用大页内存（Hugepages）</summary>

部署 Cozystack：[如何启用大页内存（Hugepages）](/docs/v1.7/install/how-to/hugepages/)。

</details>
<br>

<details>
<summary>如果云提供商不支持 MetalLB 该怎么办？</summary>

大多数云提供商不支持 MetalLB。
作为替代方案，你可以使用外部 IP（external IPs）方式暴露主 Ingress 控制器。

在 Hetzner 上部署时，请遵循专用的 [Hetzner 安装指南](/docs/v1.7/install/providers/hetzner/)。
在其他云提供商上部署时，请遵循 [Cozystack 安装指南——公网 IP 配置](/docs/v1.7/install/cozystack/platform/#4b-node-public-ip-setup)。

</details>
<br>

<details>
<summary>公网环境下的 Kubernetes 部署</summary>

部署 Cozystack：[在公网环境中部署](/docs/v1.7/install/how-to/public-ip/)。

</details>

## 运维操作

<details>
<summary>如何通过 ingress-controller 启用仪表盘访问</summary>

更新你的 `ingress` 应用并在其中启用 `dashboard: true` 选项。
随后即可通过 `https://dashboard.<your_domain>` 访问仪表盘。

</details>
<br>

<details>
<summary>如何使用 FluxCD 或 ArgoCD 配置 Cozystack</summary>

Cozystack 应用本质上是普通的 Kubernetes 资源，因此 GitOps 工作流无需针对平台做任何特殊适配：将 FluxCD 或 ArgoCD 指向存放你的 `Tenant`、`Kubernetes` 及各类应用清单的仓库，像调谐其他任意对象一样调谐它们即可。每个应用的字段说明均记录在各自的应用参考页面中。

目前暂无持续维护的参考仓库。此前的示例仓库编写于 Cozystack 1.0 之前，已不再匹配当前资源定义，因此已下线归档，以免造成误导。

</details>
<br>

<details>
<summary>如何为租户用户生成 kubeconfig</summary>

已迁移至[如何为租户用户生成 kubeconfig](/docs/v1.7/operations/faq/generate-kubeconfig/)。

</details>
<br>

<details>
<summary>如何使用 ServiceAccount 令牌访问 API</summary>

请参见[使用 ServiceAccount 令牌访问 API](/docs/v1.7/operations/faq/serviceaccount-api-access/)。

</details>
<br>

<details>
<summary>如何轮换证书颁发机构（CA）</summary>

已迁移至集群维护：[如何轮换证书颁发机构（CA）](/docs/v1.7/operations/cluster/rotate-ca/)。

</details>
<br>

<details>
<summary>如何清理 etcd 状态</summary>

已迁移至故障排查：[如何清理 etcd 状态](/docs/v1.7/operations/troubleshooting/etcd/#how-to-clean-up-etcd-state)。

</details>

## 组件包集合（Bundles）

<details>
<summary>如何覆盖特定组件的参数</summary>

已迁移至集群配置：[组件参考](/docs/v1.7/operations/configuration/components/#overwriting-component-parameters)。

</details>
<br>

<details>
<summary>如何禁用组件包集合中的部分组件</summary>

已迁移至集群配置：[组件参考](/docs/v1.7/operations/configuration/components/#enabling-and-disabling-components)。

</details>
