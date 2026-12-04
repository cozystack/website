---
title: 核心概念
linkTitle: 核心概念
description: 了解 Cozystack 的核心概念，包括管理集群、租户、变体以及 PackageSource/Package 生命周期。
weight: 10
aliases:
- /docs/v1.7/concepts
source_digest: sha256:e4157a72174bcd00bc71255e6aa569ba32e4aa02aaa6924fa885e98238aa5c3b
l10n: mt
translation_review: auto-reviewed
---

Cozystack 是一个开源、Kubernetes 原生的平台，可将裸金属或虚拟化基础设施转化为功能完备的多租户云平台。
其核心由以下几个基础构件组成：

- 运行平台本身的**管理集群（management cluster）**；
- 提供严格层级隔离的**租户（tenant）**；
- 为用户提供独立 Kubernetes 控制平面的**租户集群（tenant cluster）**；
- 丰富的**托管应用（managed applications）**和虚拟机目录；
- 将上述组件组装成开箱即用技术栈的**变体（variant）**。

理解这些概念如何协同工作，将帮助你高效地规划、部署和运维 Cozystack，无论你是构建内部开发者平台还是公有云服务。

## 管理集群

Cozystack 是一套运行在 Kubernetes 集群之上的服务体系，通常部署在裸金属或虚拟机上的 Talos Linux 之上。
该 Kubernetes 集群被称为**管理集群**，以突出其角色并与租户 Kubernetes 集群相区分。
只有 Cozystack 管理员拥有管理集群的完全访问权限。

管理集群用于部署预配置的应用，包括租户、系统组件、托管应用、虚拟机和租户集群。
Cozystack 用户可以通过控制面板和 API 与管理集群交互并部署托管应用。
但他们没有管理员权限，也不能在管理集群中部署自定义应用，而是应使用租户集群运行自有工作负载。

## 租户（Tenant） {#tenant}

Cozystack 中的**租户**是隔离和安全的基本单位，类似于 Kubernetes 命名空间但具备更广的边界和能力。
每个租户代表一个拥有独立资源、网络和 RBAC（基于角色的访问控制）的隔离环境。
部分云服务商将类似概念称为“项目（projects）”。

当 Cozystack 用于构建私有云和内部开发平台时，一个租户通常归属于某个团队或子团队。
在托管服务业务中（以 Cozystack 作为公有云底座），一个租户则可归属于某位客户。

更多内容请参阅 [Tenant 系统](/docs/v1.7/guides/tenants/)。

## 租户集群（Tenant 集群）

用户可以在自己的租户中部署独立的 Kubernetes 集群。
它们并非管理集群中的命名空间，而是完整的 Kubernetes-in-Kubernetes 集群。

Tenant 集群即许多云服务商所称的“托管 Kubernetes（Managed Kubernetes）”。
它们广泛用于开发、测试和生产环境。

更多内容请参阅[租户 Kubernetes 集群](/docs/v1.7/kubernetes/)。

## 托管应用

Cozystack 内置了一套**托管应用**（服务）目录，让你能以极低成本在平台上快速部署各类服务。
其中包括关系型数据库（PostgreSQL、MySQL/MariaDB）、NoSQL 与消息队列（Redis、NATS、Kafka、RabbitMQ）、负载均衡器等。

在 Cozystack 的体系中，租户、租户 Kubernetes 集群和虚拟机同样属于托管应用。
它们使用完全相同的用户工作流创建，并与其他应用一样通过 Helm 和 Flux 进行管理。

更多内容请参阅[托管应用](/docs/v1.7/applications/)。

## Cozystack API

Cozystack 没有采用专有 API 或仅限 UI 的管理方式，而是通过 [Kubernetes 自定义资源（Custom Resources）](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/)和标准 Kubernetes API 对外提供能力，可通过 REST API、`kubectl` 客户端以及 Cozystack 控制面板访问。

这一方式与基于角色的访问控制天然契合。
非管理员用户可以使用 `kubectl` 访问管理集群，但其 kubeconfig 仅授权他们在自己的租户内创建自定义资源。

更多内容请参阅 [Cozystack API](/docs/v1.7/cozystack-api/)。

## 变体

变体（Variant）是 Cozystack 的预定义配置组合，决定了启用哪些 bundle 和组件。
每个变体都经过完整测试、版本化管理，并确保整体协同工作。
变体能够简化安装流程、降低错误配置风险，让你更轻松地为部署选择合适的功能集。

更多内容请参阅[变体](/docs/v1.7/operations/configuration/variants/)。

## PackageSource 与 Package

`PackageSource` 和 `Package` 是驱动 Cozystack 整个应用生命周期的两个自定义资源定义（CRD）。

- **PackageSource**（集群作用域）定义“有哪些可用内容”：它引用一个定期轮询外部仓库的 Flux 源（OCIRepository 或 GitRepository），列出可用变体、声明依赖关系，并指定组成每个应用的组件。
- **Package**（集群作用域）定义“实际部署哪些内容”：它从 PackageSource 中选择一个变体，提供按组件粒度的参数覆盖，并触发创建用于管理实际 Kubernetes 资源的 HelmRelease。

两者共同构成一条声明式流水线：外部 chart 经由 Flux 源和制品生成器流转为就绪可装的 Helm chart，随后由 Package 实例化为运行中的工作负载。

### OCIRepository：平台源与包源

Cozystack 使用两个 OCIRepository 资源来管理更新流程，确保迁移任务在任何组件升级之前执行。

#### 初始 OCIRepository（`cozystack-platform`）

在引导阶段由 `cozystack-operator` 创建。Operator 接收平台源 URL（例如 `oci://ghcr.io/cozystack/cozystack/cozystack-packages`），并创建名为 `cozystack-platform` 的 OCIRepository。该仓库指向 Platform chart 制品，通过安装器值（`platformSourceUrl`、`platformSourceRef`）配置，并提供用于执行迁移和创建次级 OCIRepository 的 Platform chart。

#### 次级 OCIRepository（`cozystack-packages`）

由 Platform Helm chart（`packages/core/platform/templates/repository.yaml`）创建。它复制 `cozystack-platform` 的 spec 并创建名为 `cozystack-packages` 的新 OCIRepository。所有 `PackageSource`（networking、monitoring、postgres-operator 等）均引用该仓库；它包含全部系统和应用 chart，并将平台源与组件 `PackageSource` 解耦。

#### 迁移执行顺序

双仓库设计确保系统迁移在任何组件更新之前完成：

```mermaid
flowchart TD
    A["Installer Chart (helm install)"]
    B["cozystack-operator starts"]
    C["Initial OCIRepository (cozystack-platform)<br/>Created by operator"]
    D["Platform Chart from initial OCIRepository"]
    E["Pre-upgrade Hooks: Run migrations sequentially<br/>Update cozystack-version ConfigMap"]
    F["Secondary OCIRepository (cozystack-packages)<br/>Created by platform chart"]
    G["PackageSources reference cozystack-packages"]
    H["System Components HelmReleases deploy"]
    
    A --> B --> C --> D --> E --> F --> G --> H
```

当发布新的平台版本并对集群执行升级时：

1. 初始 OCIRepository（`cozystack-platform`）提供新版本的 Platform chart。
2. 在 `helm upgrade` 期间，Platform chart 的 `pre-upgrade` hook 按顺序执行迁移（从当前版本到目标版本）。
3. 每个迁移脚本执行必要的数据与资源转换，并更新 `cozystack-version` ConfigMap。
4. 迁移完成后，Platform chart 创建或更新 `cozystack-packages` OCIRepository。
5. 各 `PackageSource` 引用 `cozystack-packages`，进而触发系统组件的调谐与更新。

这既保证了迁移一定先于组件升级运行，也确保了迁移脚本与正在部署的 chart 版本完全一致。

### 调谐流程

从外部仓库到运行中 Kubernetes 资源的完整调谐链路如下：

```mermaid
flowchart TD
    REG["External Helm Registry<br/>(OCI Registry or Git Repo)"]
    SRC["Flux Source<br/>(OCIRepository / GitRepository)<br/>Periodically polls the registry"]
    PS["PackageSource<br/>(cluster-scoped)<br/>Defines variants, dependencies,<br/>libraries, and components"]
    AG["ArtifactGenerator<br/>(in cozy-system namespace)<br/>Builds an ExternalArtifact<br/>for each component"]
    EA["ExternalArtifact<br/>Assembled Helm chart<br/>ready for installation"]
    PKG["Package<br/>(cluster-scoped)<br/>Selects variant + per-component values"]
    HR["HelmRelease<br/>(namespace-scoped)<br/>References ExternalArtifact via chartRef"]
    K8S["Kubernetes Resources<br/>(Pods, Services, ConfigMaps, Secrets, ...)"]

    REG --> SRC
    PS -->|"references via sourceRef"| SRC
    PS -->|"reconciler creates"| AG
    AG -->|"reads charts from"| SRC
    AG --> EA
    PKG -->|"triggers creation of"| HR
    HR -->|"references via chartRef"| EA
    HR --> K8S
```

ExternalArtifact 的命名遵循 `<packagesource>-<variant>-<component>` 模式，其中点号会被替换为连字符以符合 Kubernetes 命名规范。例如，名为 `cozystack.keycloak`、变体为 `default`、组件为 `keycloak` 的 PackageSource 会生成 `cozystack-keycloak-default-keycloak`。

### Package 依赖关系

PackageSource 的变体可以声明 `dependsOn`，在所有依赖就绪前阻塞 HelmRelease 的创建：

```mermaid
flowchart LR
    A["Package A"]
    B["Package B"]
    CHECK{"All dependencies<br/>Ready?"}
    C["Package C"]
    HR["HelmRelease for C"]

    A -->|"status: Ready"| CHECK
    B -->|"status: Ready"| CHECK
    CHECK -->|"Yes"| HR
    CHECK -->|"No"| WAIT["Package C waits"]
```

当所有依赖均报告 `Ready` 状态时，依赖方 Package 才会继续创建其 HelmRelease。否则，该 Package 会保持等待状态直到条件满足。

PackageSource 在两个层级上使用依赖关系：

- **变体级**（`spec.variants.dependsOn[]`）：引用其他 Package 名称。`PackageReconciler` 会在创建任何 HelmRelease 之前检查所有依赖是否已就绪。这确保了基础设施包（如 CNI、存储）在依赖包尝试安装前已完全运行。Package 上的 `spec.ignoreDependencies` 字段可针对特定依赖跳过此检查。
- **组件级**（`spec.variants.components.install.dependsOn[]`）：转换为 HelmRelease 资源上的 `spec.dependsOn[]` 字段。这类依赖用于保证单个包安装过程中各组件的正确顺序。

### 命名空间与配置值管理

当 `PackageReconciler` 为某个 Package 创建 HelmRelease 时，还会同步完成以下操作：

- **创建命名空间**：创建组件 `Install.namespace` 字段声明的命名空间，并按需打上 `cozystack.io/system=true` 和 `pod-security.kubernetes.io/enforce=privileged` 等标签。
- **注入集群级配置**：通过 `cozystack-values` Secret 实现。**CozyValuesReplicator** 会监听 `cozy-system` 中的该 Secret，并将其复制到所有带有 `cozystack.io/system=true` 标签的命名空间。每个 HelmRelease 都通过 `valuesFrom` 引用该 Secret，确保所有组件获取一致的平台配置。

### 更新流程

当新版本 chart 推送到镜像仓库后，更新会沿着调谐链路自动传播：

```mermaid
flowchart TD
    PUSH["Push new chart version<br/>to OCI registry"]
    FLUX["Flux detects digest change<br/>(periodic polling)"]
    REBUILD["ArtifactGenerator rebuilds<br/>ExternalArtifact"]
    UPGRADE["HelmRelease triggers<br/>helm upgrade"]
    DEPLOY["New version deployed"]

    PUSH --> FLUX
    FLUX --> REBUILD
    REBUILD --> UPGRADE
    UPGRADE --> DEPLOY
```

如需立即触发同步而无需等待下一个轮询周期（Flux 源位于 `cozy-system` 命名空间）：

```text
flux reconcile source oci <source-name> --namespace cozy-system
```

如果只更新应用配置值而不更改 chart 版本，可直接 patch 对应的 Package CR。
配置值按组件组织在 `spec.components.<component-name>.values` 下：

```text
kubectl patch package <name> --type merge --patch '{"spec":{"components":{"<component-name>":{"values":{"key":"value"}}}}}'
```

### 回滚策略

回滚 Package 有三种方式，按推荐程度从高到低排列：

**GitOps 回滚（推荐）：**将先前的 chart 版本重新推送到 OCI 镜像仓库。Flux 检测到变更后会通过标准调谐流程触发升级，将应用回退到“旧”版本。

```mermaid
flowchart LR
    PUSH["Push previous chart<br/>to registry"]
    FLUX["Flux detects change"]
    UP["Helm upgrade<br/>to previous version"]
    OK["Rollback complete"]

    PUSH --> FLUX --> UP --> OK
```

**紧急回滚：**直接运行 `helm rollback` 并暂停（suspend）对应的 HelmRelease，防止 Flux 重新应用较新版本。这种方式绕过了 GitOps 流程，仅应在紧急情况下使用。

```mermaid
flowchart LR
    ROLLBACK["helm rollback<br/>&lt;release&gt; &lt;revision&gt;"]
    SUSPEND["flux suspend helmrelease<br/>&lt;name&gt;"]
    NOTE["Flux will NOT re-apply<br/>while suspended"]

    ROLLBACK --> SUSPEND --> NOTE
```

**受控回滚：**先暂停 HelmRelease，再运行 `helm rollback`，在仓库中修复 chart 后再恢复 HelmRelease。

```mermaid
flowchart TD
    S1["Suspend HelmRelease"]
    S2["helm rollback"]
    S3["Fix chart in registry"]
    S4["Resume HelmRelease"]
    S5["Flux reconciles<br/>with fixed chart"]

    S1 --> S2 --> S3 --> S4 --> S5
```

### FluxPlunger 自动恢复

FluxPlunger 是一个自动恢复组件，用于处理常见的 HelmRelease 错误 “has no deployed releases”。当 Helm 的 release 状态变得不一致时会触发该错误。

```mermaid
flowchart TD
    ERR["HelmRelease enters error state<br/>'has no deployed releases'"]
    DETECT["FluxPlunger detects the error"]
    FIND["Finds the last release Secret"]
    SUSPEND["Suspends HelmRelease"]
    ANNOTATE["Records processed version<br/>in annotation (crash recovery)"]
    DEL["Deletes the stale Secret"]
    RESUME["Resumes HelmRelease"]
    REINSTALL["Flux performs a clean reinstall"]

    ERR --> DETECT
    DETECT --> FIND
    FIND --> SUSPEND
    SUSPEND --> ANNOTATE
    ANNOTATE --> DEL
    DEL --> RESUME
    RESUME --> REINSTALL
```

如果 FluxPlunger 在处理中途崩溃，`flux-plunger.cozystack.io/last-processed-version` 注解可确保它在下一次调谐时正确恢复执行。

### 生命周期操作汇总

| 操作 | 执行方式 | 负责组件 |
| --- | --- | --- |
| 更新 chart 版本 | 向 OCI 镜像仓库推送新 chart | Flux + ArtifactGenerator |
| 更新配置值 | Patch Package CR | Package 控制器 + HelmRelease |
| 加速同步 | `flux reconcile source oci <name>` | 手动触发 |
| GitOps 回滚 | 向仓库推送先前版本的 chart | Flux（标准流程） |
| 紧急回滚 | `helm rollback` + 暂停 HelmRelease | 人工介入 |
| 错误恢复 | 通过 FluxPlunger 自动执行 | FluxPlunger 控制器 |

## cozypkg CLI

`cozypkg` 是一个用于交互式管理 Package 和 PackageSource 资源的命令行工具。
它自动处理依赖解析、变体选择以及带级联分析的安全删除，让你无需手动编写 YAML 清单。

### 安装

每个 Cozystack 版本都会提供适用于 Linux、macOS 和 Windows（amd64 与 arm64）的预构建二进制程序。

### 常用命令

#### `cozypkg add`：安装 Package

安装一个或多个包并自动解析依赖：

```text
cozypkg add cozystack.keycloak cozystack.monitoring
cozypkg add --file packages.yaml
```

针对每个包，`cozypkg add` 会：

1. 在集群中查找对应的 PackageSource。
2. 如果存在多个可用变体，提示你选择其一。
3. 解析所有传递依赖（拓扑排序）。
4. 按依赖优先的顺序创建 Package 资源，并跳过已安装的包。

#### `cozypkg list`：列出 Package

```text
cozypkg list                          # Available PackageSources
cozypkg list --installed              # Installed Packages
cozypkg list --installed --components # Installed Packages with component details
```

示例输出：

```text
NAME                  VARIANT   READY   STATUS
cozystack.networking  cilium    True    reconciliation succeeded, generated 2 helmrelease(s)
cozystack.keycloak    default   False   DependenciesNotReady
```

#### `cozypkg del`：删除 Package

借助反向依赖分析安全移除包：

```text
cozypkg del cozystack.keycloak
```

在删除之前，`cozypkg del` 会列出有哪些其他已安装的包依赖于目标包并要求确认。随后按逆拓扑顺序（先删除依赖方）移除各包。

#### `cozypkg dot`：可视化依赖关系

以 GraphViz DOT 格式生成依赖关系图：

```text
cozypkg dot | dot -Tpng > dependencies.png
cozypkg dot --installed --components   # Component-level graph of installed packages
```

缺失的依赖会以红色高亮标出，便于快速定位不完整的安装状态。

### cozypkg 在生命周期中的位置

```mermaid
flowchart LR
    USER["User"]
    CLI["cozypkg add"]
    PKG["Package CR"]
    CTRL["Package Controller"]
    HR["HelmRelease"]

    USER -->|"selects variant"| CLI
    CLI -->|"creates"| PKG
    PKG -->|"reconciled by"| CTRL
    CTRL -->|"creates"| HR
```

`cozypkg` 仅操作 `Package` 和 `PackageSource` 自定义资源。
它不直接与 HelmRelease、ArtifactGenerator 或 Flux 源交互——这些底层对象均由上述控制器负责管理。

你也可以随时使用 `kubectl` 替代 `cozypkg` 来管理 Package 资源。
`cozypkg` 只是将变体选择、依赖排序和级联分析自动化了。
