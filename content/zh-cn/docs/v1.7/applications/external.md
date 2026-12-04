---
title: 向 Cozystack 目录添加外部应用
linkTitle: 外部应用
description: 了解如何从外部源添加托管应用
weight: 5
source_digest: sha256:6908f412c72f5f837e8a38baf746adaa38fa65c7b085d1a477c1d0013b44d695
l10n: mt
translation_review: auto-reviewed
---

除标准应用目录外，Cozystack 管理员还可以添加来自外部源的应用。
这些应用会出现在同一个目录中，对平台用户而言与常规托管应用别无二致。

本指南介绍外部应用包的目录结构以及如何将其添加到 Cozystack 集群。

完整的可用示例请参阅 [github.com/cozystack/external-apps-example](https://github.com/cozystack/external-apps-example)。

{{% note %}}

本页介绍的是基于 Git 和 HelmRelease 的引导方式。仓库也可以发布为 OCI 制品，并使用[应用市场](/docs/v1.7/marketplace/)中介绍的 `PackageSource` 模型通过一条命令接入。两种方式可以在同一个集群中共存，本页所述的流水线不受影响。

{{% /note %}}

与标准 Cozystack 应用一样，外部应用包使用 Helm 和 FluxCD。
要进一步了解如何开发应用包，请阅读 Cozystack [开发者指南](/docs/v1.7/development/)。

## 仓库结构

外部应用仓库的目录布局如下：

```text
init.yaml                        # Bootstrap manifest (GitRepository + HelmRelease)
scripts/
  package.mk                     # Shared Makefile targets for app charts
  update-appdef.sh               # Syncs generated chart schemas into the ApplicationDefinitions
packages/
  core/platform/                 # Platform chart: namespaces, operators, HelmCharts, ApplicationDefinitions
  apps/<app-name>/               # Helm chart for each user-installable application
```

- `packages/core/platform`——由 FluxCD 部署的 Helm Chart。它通过 `ApplicationDefinition` CRD 注册所有应用，创建所需的命名空间、部署 Operator，并定义指向同一 Git 仓库中各应用 Chart 的 `HelmChart` 资源。
- `packages/apps/<app-name>`——标准 Helm Chart，用于渲染实际的 Kubernetes 资源（CRD、ConfigMap、Secret 等）。

## 平台 Chart

平台 Chart（`packages/core/platform/`）是核心部分，包含以下模板：

### 命名空间

为 Operator 和系统组件创建命名空间：

```yaml
apiVersion: v1
kind: Namespace
metadata:
  labels:
    cozystack.io/system: "true"
  name: external-<operator-name>
```

### HelmCharts

定义 `HelmChart` 资源，告知 FluxCD 每个应用 Chart 在 Git 仓库中的位置：

```yaml
apiVersion: source.toolkit.fluxcd.io/v1
kind: HelmChart
metadata:
  name: external-apps-<app-name>
  namespace: cozy-public
spec:
  interval: 5m
  chart: ./packages/apps/<app-name>
  sourceRef:
    kind: GitRepository
    name: external-apps
  reconcileStrategy: Revision
```

请使用 `reconcileStrategy: Revision`，这样即使 Chart 使用静态的 `version: 0.0.0`，每当 Git 内容发生变化时也能触发重新调谐。

### Operator 部署

如果应用需要 Operator，请通过 `HelmRepository` 和 `HelmRelease` 进行部署：

```yaml
apiVersion: source.toolkit.fluxcd.io/v1
kind: HelmRepository
metadata:
  name: <operator-name>
  namespace: external-<operator-name>
spec:
  type: oci
  interval: 5m
  url: oci://ghcr.io/<org>/charts
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: <operator-name>
  namespace: external-<operator-name>
spec:
  interval: 5m
  releaseName: <operator-name>
  targetNamespace: external-<operator-name>
  chart:
    spec:
      chart: <operator-chart-name>
      sourceRef:
        kind: HelmRepository
        name: <operator-name>
      version: '1.2.3' # pin an exact operator version to keep installs reproducible
```

### ApplicationDefinitions

使用 `ApplicationDefinition` 将每个应用注册到 Cozystack 控制台：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: ApplicationDefinition
metadata:
  name: <app-name>
spec:
  application:
    kind: <AppKind>
    singular: <appkind>
    plural: <appkinds>
    openAPISchema: '{"title":"Chart Values","type":"object","properties":{...}}'
  release:
    chartRef:
      kind: HelmChart
      name: external-apps-<app-name>
      namespace: cozy-public
    labels:
      sharding.fluxcd.io/key: tenants
    prefix: <app-name>-
  dashboard:
    category: <Category>
    singular: <Human-readable Name>
    plural: <Human-readable Names>
    description: <Short description.>
    tags:
      - <tag>
    icon: <base64-encoded SVG>
    keysOrder:
      - - apiVersion
      - - appVersion
      - - kind
      - - metadata
      - - metadata
        - name
      - - spec
        - <field>
```

请遵循以下命名规范（与 Cozystack 主仓库保持一致）：

| 字段 | 规范 | `my-app` 示例 |
| --- | --- | --- |
| `metadata.name` | 小写字母，允许使用连字符 | `my-app` |
| `application.kind` | 大驼峰（PascalCase），不含连字符 | `MyApp` |
| `application.singular` | 小写字母，不含连字符 | `myapp` |
| `application.plural` | 小写字母，不含连字符 | `myapps` |
| `release.prefix` | `<metadata.name>-` | `my-app-` |
| `openAPISchema` 标题 | 始终为 `"Chart Values"` | — |

`openAPISchema` 字段包含一个单行 JSON 字符串，用于描述应用 values 的 schema——即 Chart 生成的 `values.schema.json` 的压缩内容。请保持两者同步：在示例仓库中，`make generate` 会调用 `scripts/update-appdef.sh` 嵌入该 schema。请注意，Kubernetes `apiextensions/v1` 的 `JSONSchemaProps` 不支持 `if`/`then`/`else`，因此 schema 不得依赖条件校验。

## 应用 Chart

`packages/apps/<app-name>/` 下的每个应用 Chart 都是标准的 Helm Chart：

```text
packages/apps/<app-name>/
  Chart.yaml
  Makefile
  values.yaml
  values.schema.json
  templates/
    <resource>.yaml
```

### Chart.yaml

```yaml
apiVersion: v2
name: <app-name>
description: <Short description>
type: application
version: 0.0.0
appVersion: "1.0.0"
```

请使用 `version: 0.0.0`——实际版本号会由 FluxCD 根据 Git 修订版本自动推导。

### Makefile

```makefile
export NAME=<app-name>
export NAMESPACE=external-<operator-name>

include ../../../scripts/package.mk

.PHONY: generate
generate:
	cozyvalues-gen -v values.yaml -s values.schema.json -r README.md
	../../../scripts/update-appdef.sh $(NAME)
```

### values.schema.json

使用 [`cozyvalues-gen`](https://github.com/cozystack/cozyvalues-gen) 根据 `values.yaml` 中的注解生成 JSON schema——这与 Cozystack 主仓库中的包采用相同的工具和注解方言。Helm 会在安装时依据此 schema 校验用户传入的 values。修改 `values.yaml` 后，请运行 `make generate` 并提交重新生成的文件。

## 引导清单

`init.yaml` 文件创建两个 FluxCD 资源，用于引导整个应用目录：

```yaml
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: GitRepository
metadata:
  name: external-apps
  namespace: cozy-public
spec:
  interval: 1m0s
  ref:
    branch: main
  timeout: 60s
  url: https://github.com/<org>/<repo>.git
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: external-apps
  namespace: cozy-system
spec:
  interval: 5m
  targetNamespace: cozy-system
  chart:
    spec:
      chart: ./packages/core/platform
      sourceRef:
        kind: GitRepository
        name: external-apps
        namespace: cozy-public
      reconcileStrategy: Revision
```

将其应用到 Cozystack 集群：

```bash
kubectl apply -f init.yaml
```

待 FluxCD 完成调谐后，这些应用就会显示在 Cozystack 控制台中。

## FluxCD 参考

以下 FluxCD 文档有助于理解本指南中使用的资源：

- [GitRepository](https://fluxcd.io/flux/components/source/gitrepositories/)
- [HelmRelease](https://fluxcd.io/flux/components/helm/helmreleases/)
- [HelmChart](https://fluxcd.io/flux/components/source/helmcharts/)
