---
title: 发布仓库
linkTitle: 发布
description: 初始化脚手架、校验并将 External-Apps 仓库推送为 OCI 制品，随后收录到社区索引中。
weight: 10
source_digest: sha256:c8557ef2bb354f22e5bd7ef18a20394c8cbb19c6f7508a09714918b29c737927
l10n: mt
translation_review: auto-reviewed
---

本指南面向**发布者**——负责打包应用并将其提供给 Cozystack 集群的开发者。内容涵盖初始化仓库脚手架、离线校验、将其推送为 OCI 制品，以及（可选）将其收录到社区索引中。

关于运维人员一侧的流程（将已发布的仓库连接到集群），请参阅[连接仓库](/docs/v1.7/marketplace/connecting/)。

## 前置条件

- `cozypkg` CLI，参见[安装 cozypkg](/docs/v1.7/install/cozystack/kubernetes-distribution/#2-install-cozypkg)。
- `flux` CLI，`cozypkg push` 使用它来构建并推送 OCI 制品。
- `git` 以及带有 `origin` 远端的检出仓库（如果你希望 `push` 自动记录制品的来源溯源信息）。替代方案见[推送](#push)。
- 具有推送权限的 OCI 镜像仓库访问权限（例如 GitHub Container Registry）。
- 如需使用 `--helm-lint` 对 chart 运行 `helm lint`，需确保 `PATH` 中有 `helm`。
- 如需使用 `--require-signature`，需确保 `PATH` 中有 `cosign`；缺少时校验会中止。

## 初始化仓库脚手架

`cozypkg init` 会生成一个完整的仓库骨架，且默认即可直接通过校验：

```bash
cozypkg init --app hello --name acme.hello ./hello-repo
```

- `--app` 为示例应用组件符合 RFC-1123 规范的名称（默认 `myapp`）。
- `--name` 为 `PackageSource` 名称（默认 `example.<app>`）。

{{% note %}}

`PackageSource` 名称必须是合法的 Kubernetes 对象名（全小写、不含下划线），且不得使用保留前缀：`cozystack.` 是平台自身的命名空间，`community.` 为保留前缀，因此 `cozypkg init` 和 `cozypkg validate` 都会拒绝这两个前缀。Kubernetes 命名规则需要由你自己遵守：两个命令都不会检查该规则，因此包含下划线或大写字母的名称会一路顺利推进，直到提交到集群时才会被 apiserver 拒绝。除此之外名称可自由选择；建议使用你的组织名作为前缀，例如 `acme.hello`。真正的防覆盖边界在集群侧：已 tap 的仓库会保留其声明的名称，若与核心组件冲突则在连接阶段被拒绝（参见[连接仓库](/docs/v1.7/marketplace/connecting/)）。

{{% /note %}}

### 仓库目录结构

脚手架生成的目录结构完全符合校验工具和平台的预期：

```text
packages/
  core/platform/sources/hello.yaml   # PackageSource: variants and components
  apps/hello/                        # application Helm chart
    Chart.yaml
    values.yaml
    templates/configmap.yaml
  system/hello-rd/                   # ApplicationDefinition registration
    Chart.yaml
    templates/cozyrd.yaml
    cozyrds/hello.yaml
README.md
```

`PackageSource` 将两个组件关联在一起：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: PackageSource
metadata:
  name: acme.hello
spec:
  sourceRef:
    kind: OCIRepository
    name: hello-packages
    namespace: cozy-system
    path: /
  variants:
    - name: default
      components:
        - name: hello
          path: apps/hello
        - name: hello-rd
          path: system/hello-rd
          install:
            namespace: cozy-system
```

- `packages/apps/hello` 是应用 chart，用于渲染面向用户的资源。
- `packages/system/hello-rd` 是配对的注册 chart，其 `cozyrds/` 资源中包含用于向 API 和控制面板注册应用的 `ApplicationDefinition`。它的 `chartRef` 以具体名称引用该应用组件装配出的制品。

将 `packages/apps/hello/templates/` 中的占位 chart 替换为你应用的实际资源，并按需在 `PackageSource` 中添加更多组件或变体即可。

## 校验

`cozypkg validate` 按与发布一致的规则检查仓库，无需接触集群。在本地检出目录上运行：

```bash
cozypkg validate ./hello-repo
```

校验过程会解析所有 `PackageSource` 和 `ApplicationDefinition`，将每个组件和库路径解析为对应的 chart 目录，检查每个 `ApplicationDefinition` 的 chart 引用是否匹配某个组件，解析 `dependsOn` 条目，并标记特权组件。

常用标志：

- `--helm-lint`：额外对每个组件 chart 运行 `helm lint`（需要安装 `helm` 二进制程序）。
- `--known-source <name>`：允许 `dependsOn` 条目引用位于本仓库之外的 `PackageSource`（可重复指定）。
- `--require-signature`：配合 `--certificate-identity` 和 `--certificate-oidc-issuer`，验证已发布 `oci://` 制品的无密钥 cosign 签名。社区索引门禁运行的正是这一检查，参见[社区索引](#the-community-index)。

你也可以传入 `oci://` 引用替代本地路径，以校验已经发布的制品；`cozypkg` 会先使用 `flux` CLI 将其拉取下来。

## 推送 {#push}

`cozypkg push` 将仓库的 `packages/` 目录树打包成单个带版本的 OCI 制品（与平台和 `cozypkg tap` 消费的制品格式一致）。推送前会自动执行校验（除非传入 `--skip-validate`），因此一旦校验失败，推送会在任何内容发布前中止：

```bash
cozypkg push oci://ghcr.io/acme/hello:v1.0.0 --path ./hello-repo
```

制品中记录的源 URL 和修订版本来自 git：即待推送目录的 `origin` 远端地址和 `git describe` 输出。`cozypkg init` 只负责生成文件，因此刚初始化的脚手架目录既没有提交也没有远端，`push` 会拒绝执行，以免发布缺少来源溯源信息的制品。你可以提交脚手架并为其配置 `origin` 远端，或者手动传入 `--source` 和 `--revision`：

```bash
cozypkg push oci://ghcr.io/acme/hello:v1.0.0 --path ./hello-repo \
  --source https://github.com/acme/hello \
  --revision v1.0.0
```

还需注意一种中间情况：git 会向上级目录查找仓库，因此位于某个无关 git 仓库内部的脚手架目录会继承上层仓库的远端和修订版本，并将其记录为该制品的来源信息。传入 `--reproducible` 可生成确定性的制品元数据。

## 社区索引 {#the-community-index}

社区索引是一个独立仓库（`cozystack/packages-index`），让运维人员能够通过 `cozypkg search` 发现已发布的仓库。该仓库目前处于规划阶段尚未正式发布，当前仅在 `hack/packages-index/` 下提供了脚手架。索引本身只存放元数据：记录各个包的位置和归属信息。制品仍托管在常规 OCI 镜像仓库中，索引不托管任何制品。

要收录一个仓库，请在 `entries/` 下添加一个元数据文件：

```yaml
name: acme.hello
ociRef: oci://ghcr.io/acme/hello
version: v1.0.0
description: A friendly sample application
maintainer: Acme <maintainers@example.com>
homepage: https://example.com/hello
tags:
  - sample
signing:
  identity: https://github.com/acme/hello/.github/workflows/release.yaml@refs/heads/main
  issuer: https://token.actions.githubusercontent.com
```

请勿在 `ociRef` 中包含标签。索引门禁和短名称 `cozypkg tap` 都会以 `<ociRef>:<version>` 的形式拼接引用；如果在 `ociRef` 中写死标签，拼出的引用会带有两个标签，从而无法被解析。

### 双通道合并策略

借鉴 krew-index 的模式，提交流程分为两条通道：

- **自动通道（Auto lane）。**如果变更未触及安全敏感字段（`ociRef`、`maintainer` 以及 `signing.identity`/`signing.issuer`），一旦新制品通过校验且由条目记录的 cosign 身份签名，即可自动合并。常规的 `version`、`description`、`homepage` 或 `tags` 更新都会走此通道，从而让“已收录包发布新版本”的流程保持高效。
- **审核通道（Review lane）。**新增条目，或任何涉及 `ociRef`、`maintainer`、`signing` 的变更均属安全敏感变更，必须在合并前经过维护者人工审核。

### 签名

两条通道的索引门禁都强制要求 cosign 签名校验。信任锚点是条目中记录的 `signing.identity`，因此如果新版本制品不是由最初批准的身份签名的，版本更新将会失败。请在你的发布工作流中使用无密钥 cosign 为制品签名，并将工作流身份和 OIDC 签发者记录在条目的 `signing` 字段中。

{{% warning %}}

签名校验仅在此处的发布阶段强制执行，而非集群连接仓库时。未收录在精选索引中的仓库在连接时不附带任何签名保证。请参阅[信任模型](/docs/v1.7/marketplace/#trust-model)。

{{% /warning %}}
