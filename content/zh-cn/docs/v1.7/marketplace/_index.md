---
title: 应用市场
linkTitle: 应用市场
description: 使用 PackageSource 模型和 cozypkg CLI 通过外部仓库扩展 Cozystack 应用目录。
weight: 48
source_digest: sha256:7d522d2d9d6a027099ae254eacd59bac974de679c54ab41377be388b0bc4866d
l10n: mt
translation_review: auto-reviewed
---

Cozystack 应用市场允许管理员通过外部仓库发布的应用来扩展内置应用目录。将仓库连接到集群后，其中的应用即可供安装；一旦完成安装，它们就会出现在同一个控制面板目录中，并像平台用户已熟悉的标准托管应用一样运行。

每个仓库都是一个自包含、带版本控制的制品包，以 OCI 制品的形式发布。开发者可以使用 `cozypkg` CLI 编写和校验仓库，运维人员通过一条命令（或在控制面板中）即可将其连接到集群，还可以选择将其收录到社区索引中以便他人发现。

{{% note %}}

应用市场基于 `PackageSource` 模型构建，是与[添加外部应用](/docs/v1.7/applications/external/)中介绍的 Git 与 HelmRelease 引导机制并存的新机制。两者可在同一集群中共存，现有的 External-Apps 流水线不受影响。

{{% /note %}}

## 工作原理

一个应用市场仓库包含一个或多个 `PackageSource` 资源。每个 `PackageSource` 声明若干变体和组件，而每个组件都是一个 Helm chart。一个可供用户安装的应用需要其中两个组件：应用 chart 本身，以及一个配对的注册 chart——后者包含用于向 Cozystack API 和控制面板注册该应用的 `ApplicationDefinition`。

整个生命周期包含两端：

- **发布**将仓库打包为 OCI 制品：`cozypkg init` 生成脚手架，`cozypkg validate` 执行离线检查，`cozypkg push` 将 `packages/` 目录树打包为单个带版本的制品并推送到任意 OCI 镜像仓库。
- **连接**将该制品注册到集群：`cozypkg tap`（或控制面板）创建一个 Flux `OCIRepository` 并将仓库中的 `PackageSource` 资源实例化。随后，`cozypkg add` 从已连接的仓库中安装单个应用，使其出现在应用目录中。

## 核心对象

| 对象 | API 组 | 作用 |
| --- | --- | --- |
| `PackageSource` | `cozystack.io/v1alpha1` | 声明仓库的变体和组件。 |
| `ApplicationDefinition` | `cozystack.io/v1alpha1` | 将组件注册为 API 和控制面板中可供用户安装的应用。 |
| `Tap` | `core.cozystack.io/v1alpha1` | 支撑控制面板“Repositories”视图的虚拟资源，用于连接、列出和断开仓库。 |
| `OCIRepository` | `source.toolkit.fluxcd.io/v1` | Cozystack 为已连接仓库的制品创建的 Flux 源。 |

已连接的仓库会保留其自身声明的 `PackageSource` 名称。如果该名称与核心组件或其他已连接仓库冲突，连接请求会被拒绝而不是覆盖原有资源，从而防止外部仓库劫持官方 `PackageSource`。系统仅比对 `PackageSource` 名称，不会将仓库注册的 `ApplicationDefinition` 资源与核心目录进行冲突校验。

## 信任模型 {#trust-model}

从已连接仓库安装应用会在你的管理集群中运行其 chart，因此只应连接你信任的来源（仅执行 tap 不会安装任何内容，只是注册来源）。

连接是一种持续订阅，而非一次性拉取。两种连接途径都会创建一个绑定到**标签（tag）**且 `interval: 5m` 的 `OCIRepository`，因此 Flux 每五分钟就会重新解析该标签，一旦标签背后出现新版本，就会拉取并重新应用其 `PackageSource` 资源。新版本中移除的内容也会同步被删除：如果发布者停止提供某个包，它会从所有已连接的集群中消失，而已安装的对应 `Package` 会进入 `Ready=False` 状态并报告 `PackageSourceNotFound`。控制该标签的人就此控制了你的集群读取的内容：向同一标签重新推送会在一个同步周期内到达所有已连接的集群。`cozypkg tap` 会拒绝摘要（digest）引用，因此在连接时无法固定到不可变摘要。

签名校验发生在**发布**阶段，而非连接阶段。`cozypkg tap` 会在创建任何资源之前校验制品的结构；而控制面板连接不会执行此校验，它只记录来源，拉取、摘要校验和 `PackageSource` 资源的实例化都会在集群中异步执行，因此损坏的 chart 会在后续安装失败时才暴露出来。两种途径都不会校验 cosign 签名，也不会在 `OCIRepository` 上设置 `spec.verify`。真正的校验关口是社区索引的 CI 门禁，它会将每个版本绑定到条目中记录的 cosign 身份；但该门禁验证的是条目合并那一刻的制品状态，而非标签之后可能重新解析到的内容。

在 `cozy-system` 中手动为 `OCIRepository` 设置 `spec.verify` 可以补齐这一缺口：设置后，Flux 会在每次拉取（包括定期触发的拉取）时检查签名。通过控制面板重新连接同一仓库会替换整个源的 spec 并清除该字段，因此重新连接后需要再次添加。发布侧的详情请参阅[发布仓库](/docs/v1.7/marketplace/publishing/#the-community-index)。

## 后续步骤

- [发布仓库](/docs/v1.7/marketplace/publishing/)：脚手架初始化、校验、推送仓库，并将其收录到社区索引中。
- [连接仓库](/docs/v1.7/marketplace/connecting/)：在集群上发现、连接、安装和断开仓库。
- [`cozypkg` 参考](/docs/v1.7/marketplace/cozypkg/)：所有命令和标志的完整说明。
