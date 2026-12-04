---
linkTitle: 开发者指南
title: Cozystack 内部机制与开发者指南
description: Cozystack 内部机制与开发说明
weight: 100
aliases:
- /docs/v1.7/development/development
source_digest: sha256:93c672373aa1ca81cbb1f872c634ba3c29b9650ecdcad2c62f8f3b9c231a5e8e
l10n: mt
translation_review: auto-reviewed
---

## 工作原理

Cozystack 是一个由 Operator 驱动的平台。其引导安装与日常管理均由运行在集群内部的一组控制器负责。整体流程如下：

1. 通过 `helm install` 应用 **Installer chart**（`packages/core/installer`）。
   它会在 `cozy-system` 命名空间中部署 `cozystack-operator` Deployment。

2. **cozystack-operator** 启动并执行一次性引导流程：
   - 从内嵌清单（`internal/crdinstall`）安装 Cozystack CRD（`Package`、`PackageSource`）。
   - 从内嵌清单（`internal/fluxinstall`）安装 Flux 组件（source-controller、helm-controller、source-watcher）。
   - 根据安装器中配置的 `platformSourceUrl` 和 `platformSourceRef` 值，创建**初始 OCIRepository**（`cozystack-platform`）。
   - 创建一个引用该初始 OCIRepository 的 `PackageSource`。

3. **调谐循环（Reconciliation loop）**接管后续管理。Operator 会监听 `PackageSource` 和 `Package` CRD，并将其转换为 Flux `HelmRelease` 对象。随后，Flux 会安装并管理实际的 Helm chart。

4. **Platform chart**（`packages/core/platform`）以常规 `Package` 的形式部署。它从 `cozystack.cozystack-platform` [Package](/docs/v1.7/operations/configuration/platform-package/) 资源中读取集群配置，并渲染出定义待安装系统组件的 bundle 清单。

   Platform chart 还会通过复制初始 OCIRepository 的 spec 来创建**次级 OCIRepository**（`cozystack-packages`）。所有 `PackageSource` 均引用此次级仓库。在升级期间，Platform chart 会在创建或更新组件 `HelmRelease` 之前，以 `pre-upgrade` hook 的方式运行迁移任务。

5. **FluxCD** 作为执行引擎，负责调谐由 Operator 创建的 `HelmRelease` 对象，从 `ExternalArtifact` 资源中拉取 chart 制品并将其应用到集群中。

关于完整的调谐链路（PackageSource → ArtifactGenerator → ExternalArtifact → Package → HelmRelease → Pods）、依赖解析、更新与回滚流程以及 `cozypkg` CLI，请参阅[核心概念](/docs/v1.7/guides/concepts/)。

### OCIRepository 与迁移流程

Cozystack 使用两个 OCIRepository 资源来管理平台更新：

| OCIRepository | 创建者 | 引用配置 |
|---|---|---|
| `cozystack-platform` | cozystack-operator | 通过安装器值配置（`platformSourceUrl`、`platformSourceRef`） |
| `cozystack-packages` | Platform chart（`repository.yaml`） | 从 `cozystack-platform` 复制 spec |

`packages/core/platform/sources/` 中的所有 `PackageSource` 均引用 `cozystack-packages`。

#### 迁移执行机制

迁移任务作为 Platform chart 中的 Helm `pre-upgrade` hook 运行：

```yaml
# packages/core/platform/templates/migration-hook.yaml
metadata:
  name: cozystack-migration-hook
  annotations:
    helm.sh/hook: pre-upgrade,pre-install
    helm.sh/hook-weight: "1"
```

迁移容器会从 `cozystack-version` ConfigMap 读取当前版本，并从 `CURRENT_VERSION` 到 `TARGET_VERSION - 1` 依次执行迁移脚本。每次迁移成功后都会更新该 ConfigMap，从而保证迁移具备幂等性，且在失败后能够断点续跑。

#### 为什么需要两个仓库？

这种分离设计确保了：

1. 初始 OCIRepository 由 Operator（通过安装器值）管理。
2. 所有 `PackageSource` 都使用统一的引用（`cozystack-packages`），而非直接指向由 Operator 管理的源。
3. Platform chart 可以在创建次级 OCIRepository 之前运行迁移任务，确保迁移始终在组件更新之前执行。

### 核心二进制程序

| 二进制程序 | 源码路径 | 作用 |
|---|---|---|
| **cozystack-operator** | `cmd/cozystack-operator` | 平台引导（CRD、Flux、平台源）、`PackageSource` 与 `Package` 调谐、`cozystack-values` Secret 复制。 |
| **cozystack-controller** | `cmd/cozystack-controller` | 工作负载与 ApplicationDefinition 调谐、控制面板管理。 |
| **cozystack-api** | `cmd/cozystack-api` | 面向 `apps.cozystack.io` 和 `core.cozystack.io` API 组的 Kubernetes API 聚合层。 |
| **cozypkg** | `cmd/cozypkg` | 用于管理 Package 的 CLI 工具，支持依赖可视化、交互式安装和删除。 |

## 仓库结构

[cozystack](https://github.com/cozystack/cozystack) 仓库的主要目录结构如下：

```shell
.
├── api             # Go types for Cozystack CRDs (Package, PackageSource, etc.)
├── cmd             # Entry points for all binaries
│   ├── cozystack-operator      # Main platform operator
│   ├── cozystack-controller    # Workload and application controllers
│   ├── cozystack-api           # Aggregated API server
│   └── cozypkg                 # Package management CLI
├── internal        # Controller and reconciler implementations
│   ├── operator                # PackageSource and Package reconcilers
│   ├── controller              # Workload, ApplicationDefinition controllers
│   ├── fluxinstall             # Embedded Flux manifests and installer
│   ├── crdinstall              # Embedded CRD manifests and installer
│   └── cozyvaluesreplicator    # Secret replication logic
├── packages        # Helm charts organized by layer
│   ├── core            # Bootstrap and platform configuration
│   ├── system          # Infrastructure operators and upstream charts
│   ├── apps            # User-facing application charts
│   └── extra           # Tenant-specific application charts
├── pkg             # Shared Go libraries
├── dashboards      # Grafana dashboards
├── hack            # Helper scripts for local development
└── docs            # Changelogs and release notes
```

你可以直接在本地修改并更新该仓库中的文件以开展开发工作。

## Package 分类

### [core](https://github.com/cozystack/cozystack/tree/main/packages/core)

`core` 目录下的包负责引导安装和平台级配置。

#### installer

用于部署 `cozystack-operator` Deployment 的 Helm chart。它会创建 `cozy-system` 命名空间、具有 `cluster-admin` 权限的 ServiceAccount，以及带有启动标志的 Operator Deployment，使其在启动时自动安装 CRD 和 Flux。Operator 镜像和平台源 URL 会在构建时注入。

#### platform

以常规 `Package` 形式部署（而非直接应用）的 Helm chart。它从 `cozystack.cozystack-platform` [Package](/docs/v1.7/operations/configuration/platform-package/) 资源中读取集群配置，并根据指定的[变体（variant）](/docs/v1.7/operations/configuration/variants/)和组件设置渲染清单，从而确定要安装哪些系统组件。

#### flux-aio

供 Operator 部署使用的 Flux 组件打包。

#### talos

Talos OS 配置资源。

{{% alert color="info" %}}
`core` 包不直接通过 Helm 安装清单，而是仅用于通过 `helm template . | kubectl apply -f -` 的方式应用。
{{% /alert %}}

### [system](https://github.com/cozystack/cozystack/tree/main/packages/system)

`system` 包用于配置管理与部署用户应用所需的系统环境。必需的系统组件在 bundle 配置中指定。

`system` 包包含两类组件：

- **Operator**（例如 `postgres-operator`、`kafka-operator`、`redis-operator`）：负责管理特定应用的完整生命周期（包括日常运维操作）的控制器。
- **无专用 Operator 的上游 Helm chart**（例如 `nats`、`ingress-nginx`）：将这些 chart 放置在 `system` 目录下，以便 `apps` 和 `extra` 包通过 Flux `HelmRelease` CR 进行部署，实质上是以 FluxCD 充当 Operator。

{{% alert color="info" %}}
`system` 包使用 Helm 安装，并由 FluxCD 管理。
{{% /alert %}}

### [apps](https://github.com/cozystack/cozystack/tree/main/packages/apps)

这些面向用户的应用会显示在控制面板中，并包含需要应用到集群的清单。

`apps` chart 充当面向用户的高层 API。它们仅定义需要暴露的参数，并通过 `values.schema.json` 进行校验，以保持接口的简洁与安全。`apps` chart 不应包含部署应用本身的业务逻辑，而应委托给对应的 Operator 或 FluxCD 处理。

根据应用是否拥有专用 Operator，`apps` 遵循以下两种模式之一：

#### 基于 Operator 的模式

当应用拥有专用 Operator（例如 PostgreSQL、MongoDB、Redis、Kafka）时，应用 chart 会创建由该 Operator 管理的 **CRD 实例**：

```
packages/system/postgres-operator/   # Operator Helm chart
packages/apps/postgres/              # App chart creates postgresql.cnpg.io/v1.Cluster CRs
```

Operator 负责所有部署细节以及日常运维操作（扩缩容、备份、故障转移）。应用 chart 只需根据用户输入创建相应的 CRD 即可。

#### 基于 HelmRelease 的模式

当应用没有专用 Operator、且 Helm chart 是其标准部署方式时，上游 chart 会存放在 `system/` 目录下，应用 chart 则创建一个指向它的 **Flux `HelmRelease` CR**：

```
packages/system/nats/                # Upstream NATS Helm chart
packages/apps/nats/                  # App chart creates helm.toolkit.fluxcd.io/v2.HelmRelease
```

在此模式下，FluxCD 充当 Operator 管理 Helm release 的生命周期。应用 chart 负责控制向用户暴露哪些上游配置值，从而提供额外的安全保障——用户无法绕过校验以任意参数部署 chart。

该模式的其他示例还包括：`extra/ingress`、`extra/seaweedfs`、`extra/monitoring`。

### [extra](https://github.com/cozystack/cozystack/tree/main/packages/extra)

与 `apps` 类似，但不会显示在应用目录中。它们只能作为租户的一部分安装，并可供安装在当前租户命名空间中的下级租户使用。

更多信息请参阅核心概念页面中的 [Tenant 系统](/docs/v1.7/guides/concepts/#tenant)。

在单个租户命名空间内，每种类型的 `extra` 应用只能部署一个实例。

`extra` 包同样遵循与 `apps` 相同的两种架构模式（基于 Operator 或基于 HelmRelease）。

{{% alert color="info" %}}
`apps` 和 `extra` 包均使用 Helm 进行应用部署，通过控制面板安装，并由 FluxCD 管理。
{{% /alert %}}

## 包结构

每个包都是一个标准的 Helm chart，包含平台所需的全部镜像和清单。我们遵循伞形 chart（umbrella chart）模式，将上游 chart 存放在 `./charts` 目录中，并在应用根目录下通过 `values.yaml` 覆盖默认配置。这种结构可以大幅简化上游 chart 的更新流程。

```shell
.
├── Chart.yaml                           # Helm chart definition and parameter description
├── Makefile                             # Common targets for simplifying local development
├── charts                               # Directory for upstream charts
├── images                               # Directory for Docker images
├── patches                              # Optional directory for upstream chart patches
├── templates                            # Additional manifests for the upstream Helm chart
├── templates/dashboard-resourcemap.yaml # Role used to display k8s resources in dashboard
├── values.yaml                          # Override values for the upstream Helm chart
└── values.schema.json                   # JSON schema used for input values validation and to render UI elements in dashboard
```

请使用 [`cozyvalues-gen`](https://github.com/cozystack/cozyvalues-gen)，根据 `values.yaml` 中的注解自动生成 `README.md` 参数表和 `values.schema.json` 模式文件。

你可以从 [Releases 页面](https://github.com/cozystack/cozyvalues-gen/releases)安装 `cozyvalues-gen` 二进制程序，并在包目录中运行 `make generate`。除了生成 schema 和 README 之外，它还会通过 `hack/update-crd.sh` 刷新该包的 `ApplicationDefinition`（`spec.application.openAPISchema` 和 `spec.dashboard.keysOrder`）。

## Helm Chart 开发原则

Cozystack 的包结构与开发工作流遵循以下原则：

### 易于更新上游 chart

原始上游 chart 必须易于更新、覆盖和修改。我们采用伞形 chart 模式：上游 chart 原样保存在 `./charts` 目录中；自定义配置放在 `values.yaml` 覆盖文件和额外的 `templates/` 中；对上游 chart 的结构性修改则通过 `patches/` 应用。这种分离设计让更新到新的上游版本变得非常直接：运行 `make update`，审查变更差异，并在需要时重新应用补丁即可。

### 本地优先的制品管理

补丁和容器镜像均存储在本地并作为包的一部分。`patches/` 目录保存对上游 chart 的全部修改，`images/` 目录包含构建所有必需镜像的 Dockerfile。这保证了完全的可复现性——构建和部署该包所需的一切都自包含在仓库中。

{{% alert color="info" %}}
目前并非所有包都在本地构建镜像，部分包仍引用外部构建的镜像。我们正在积极推进全面本地镜像构建，以实现完全的自包含与可复现性。
{{% /alert %}}

### 本地开发与测试工作流

每个包都必须易于在本地针对真实集群进行更新和测试，而不必依赖 CI。标准的 `make` 目标（`make image`、`make diff`、`make apply`）提供了快速反馈闭环：在开发者的工作站上即可完成构建镜像、对比渲染清单与线上集群的差异以及应用变更。

### 无外部运行时依赖

包在运行时不得依赖外部资源。所有 chart、镜像和补丁都纳入仓库管理。这确保构建和部署过程具备确定性，不会因上游镜像仓库故障、标签被移除或网络问题而中断。

{{% alert color="info" %}}
如上所述，完全的镜像自包含仍在推进中。部分包目前仍会从外部镜像仓库拉取镜像——这是一个已知差距，我们计划在资源允许的情况下逐步补齐。
{{% /alert %}}

## 开发指南

### Buildx 配置

要构建镜像，你需要安装并配置 [`docker buildx`](https://github.com/docker/buildx) 插件。

除了内置构建器外，你还可以[配置其他构建器](https://docs.docker.com/build/builders/)，使其支持远程构建或多架构构建。以下示例展示如何创建一个使用 `kubernetes` 驱动的构建器，让你直接在 Kubernetes 集群中构建镜像：

```bash
docker buildx create \
  --bootstrap \
  --name=buildkit \
  --driver=kubernetes \
  --driver-opt=namespace=tenant-kvaps,replicas=2 \
  --platform=linux/amd64 \
  --platform=linux/arm64 \
  --use
```

或者，省略 --driver* 选项以在本地 Docker 环境中搭建构建环境。

`make image` 默认同时为 `linux/amd64` 和 `linux/arm64` 构建镜像，因此构建器必须同时支持这两个平台（如上述示例所示）。可通过传入 `BUILDER=<name>` 指定使用的构建器。Go 构建器会在构建平台上进行原生交叉编译，因此只有镜像内的软件包安装步骤需要在仿真环境中运行；本地 Docker 构建器需要为另一架构注册 QEMU（或在 Apple Silicon 上启用 Rosetta）。如需构建其他架构，请设置 `PLATFORM`，例如 `PLATFORM=linux/amd64` 用于单架构构建。

使用 `LOAD=1 PUSH=0` 会将镜像加载到本地 Docker 镜像存储中而非推送到远端，且仅针对宿主机架构进行构建（因为传统本地镜像存储不支持加载多平台镜像）。`talos` 和 `testing` 包始终只构建 `linux/amd64`，因为其产物仅在该架构上运行。

### 包管理

每个应用都包含一个 Makefile 以简化开发流程。我们对每个包遵循以下统一命令：

```shell
make update  # Update Helm chart and versions from the upstream source
make image   # Build Docker images used in the package
make show    # Show output of rendered templates
make diff    # Diff Helm release against objects in a Kubernetes cluster
make apply   # Apply Helm release to a Kubernetes cluster
```

例如，更新 Cilium 的步骤如下：

```shell
cd packages/system/cilium         # Go to application directory
make update                       # Download new version from upstream
make image                        # Build cilium image
git diff .                        # Show diff with changed manifests
make diff                         # Show diff with applied cluster manifests
make apply                        # Apply changed manifests to the cluster
kubectl get pod -n cozy-cilium    # Check if everything works as expected
git commit -m "Update cilium"     # Commit changes to the branch
```

使用更新后的 chart 构建 Cozystack 容器：

```shell
cd packages/core/installer        # Go to the cozystack package
make image-packages               # Build packages image
make apply                        # Apply to the cluster
kubectl get pod -n cozy-system    # Check if everything works as expected
kubectl get hr -A                 # Check HelmRelease objects
```

{{% alert color="info" %}}
重新构建镜像时，请通过 `REGISTRY` 环境变量指定你的 Docker 镜像仓库。

欢迎随时查阅各个 Makefile 的内容，以深入了解其具体构建逻辑。
{{% /alert %}}

### 测试

平台提供了一个 [`e2e.sh`](https://github.com/cozystack/cozystack/blob/main/hack/e2e.sh) 脚本，用于执行以下任务：

- 启动三台 QEMU 虚拟机
- 配置 Talos Linux
- 安装 Cozystack
- 等待所有 HelmRelease 安装完成
- 执行额外检查，确保各组件正常运行

你可以在本地运行 `e2e.sh`，也可以直接在 Kubernetes 容器中运行。

要在 Kubernetes 集群中运行测试，请进入 `packages/core/testing` 目录并执行以下命令：

```shell
make apply    # Create testing sandbox in Kubernetes cluster
make test     # Run the end-to-end tests in existing sandbox
make delete   # Remove testing sandbox from Kubernetes cluster
```

{{% alert color="warning" %}}
⚠️ 要在 Kubernetes 集群中运行端到端测试，你的节点必须具备足够的可用资源以创建 3 台虚拟机并存储所部署应用的数据。

建议使用父 Cozystack 集群的裸金属节点。
{{% /alert %}}

### 动态开发环境

如果你希望在虚拟机中开发 Cozystack，而不是修改现有集群，可以复用测试环境中的同一套沙箱。`packages/core/testing` 中的 Makefile 还提供了以下附加选项：

```shell
make exec     # Opens an interactive shell in the sandbox container.
make login    # Downloads the kubeconfig into a temporary directory and runs a shell with the sandbox environment; mirrord must be installed.
make proxy    # Enable a SOCKS5 proxy server; mirrord and gost must be installed.
```

你可以在浏览器中配置 SOCKS5 代理，以访问沙箱内运行的集群服务。Firefox 有一款方便的扩展可用于快速开关代理：

- [Proxy Toggle](https://addons.mozilla.org/en-US/firefox/addon/proxy-toggle/)
