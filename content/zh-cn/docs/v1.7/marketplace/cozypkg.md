---
title: cozypkg 参考
linkTitle: cozypkg 参考
description: cozypkg 应用市场 CLI 的命令与标志参考。
weight: 30
source_digest: sha256:381e10372978312d069053861fa2bd37f2b5002775d1fd7a95c963a8f19b418f
l10n: mt
translation_review: auto-reviewed
---

`cozypkg` 是用于编写、发布和管理 Cozystack 应用市场仓库的 CLI 工具。本页为命令参考；面向任务的操作指南请参阅[发布仓库](/docs/v1.7/marketplace/publishing/)和[连接仓库](/docs/v1.7/marketplace/connecting/)。

所有创建或读取集群资源的命令均支持 `--kubeconfig`，未指定时默认回退到 `~/.kube/config` 或 `KUBECONFIG` 环境变量。创建集群作用域资源需要 `cluster-admin` 权限。

`push` 以及所有读取 `oci://` 引用的操作（包括 `tap`、针对制品执行 `validate`，以及针对 `oci://` 索引执行 `search` 或短名称 `tap`）都会调用外部 `flux` 二进制程序。使用这些功能时，`flux` 必须在你的 `PATH` 中。其拉取操作运行在本机，并使用本机配置的镜像仓库凭据。

## 环境变量

- `COZYPKG_INDEX`：`search` 和短名称 `tap` 使用的默认索引位置。可以是本地目录或 `oci://` 引用，可被 `--index` 覆盖。

## 编写与发布

### `cozypkg init [directory]`

基于 `PackageSource` 模型初始化一个新仓库脚手架：生成一个带单个变体及配对应用 / `-rd` 组件的 `PackageSource`，可直接用于校验和推送。生成的目录结构无需修改即可通过 `cozypkg validate`。

| 标志 | 说明 |
| --- | --- |
| `--app <label>` | 示例应用/组件的名称，须为符合 RFC-1123 规范的标签（默认 `myapp`）。 |
| `--name <name>` | `PackageSource` 名称（默认 `example.<app>`）。`init` 仅校验是否使用了保留前缀 `cozystack.` 和 `community.`，不做其他检查。该名称同时必须是合法的 Kubernetes 对象名，但 `init` 和 `validate` 均不检查此项，因此像 `Acme_Hello` 这样的名称可以正常生成并推送，直到提交到集群时才会被拒绝；与核心组件重名的情况同样如此。 |

```bash
cozypkg init --app hello --name acme.hello ./hello-repo
```

### `cozypkg validate <repository-path-or-oci-ref>`

按与发布相同的标准离线校验仓库，无需安装任何内容。它会解析所有 `PackageSource` 和 `ApplicationDefinition`，将组件和库路径解析到对应的 chart，检查 chart 引用是否匹配某个组件，解析 `dependsOn`，并标记特权组件。支持传入本地路径或 `oci://` 引用（后者会先通过 `flux` CLI 拉取）。

| 标志 | 说明 |
| --- | --- |
| `--helm-lint` | 对每个组件 chart 运行 `helm lint`（需要安装 `helm` 二进制程序）。 |
| `--known-source <name>` | 允许 `dependsOn` 引用但未在本仓库中定义的 `PackageSource` 名称（可重复指定）。 |
| `--require-signature` | 要求 OCI 制品具有有效的无密钥 cosign 签名（需要 `cosign` 二进制程序及 `oci://` 引用）。 |
| `--certificate-identity <id>` | 配合 `--require-signature` 使用的预期 cosign 证书身份。 |
| `--certificate-oidc-issuer <url>` | 配合 `--require-signature` 使用的预期 cosign 证书 OIDC 签发者。 |
| `--allow-reserved-names` | 允许使用保留前缀 `cozystack.`/`community.`。仅在调用方侧生效；索引门禁绝不会开启此项。 |

```bash
cozypkg validate ./hello-repo --helm-lint
```

### `cozypkg push <oci-ref>`

校验仓库并使用 `flux` CLI 将其 `packages/` 目录树推送为单个带版本的 OCI 制品（与平台和 `cozypkg tap` 消费的制品格式一致）。未显式指定时，源 URL 和修订版本会从该目录的 git `origin` 远端和 `git describe` 读取；如果目标目录不是带有 `origin` 远端的 git 检出仓库，`push` 会停止执行并要求提供 `--source` 和 `--revision`，以免发布缺乏来源溯源信息的制品。

| 标志 | 说明 |
| --- | --- |
| `--path <dir>` | 仓库根目录路径，必须包含 `packages/`（默认 `.`）。 |
| `--source <url>` | 记录在制品中的源 URL（默认为 git `origin` 远端地址）。 |
| `--revision <rev>` | 记录在制品中的修订版本（默认为 `git describe:sha`）。 |
| `--reproducible` | 向 `flux` 传递 `--reproducible` 以生成确定性的制品元数据。 |
| `--helm-lint` | 在推送前校验阶段同时运行 `helm lint`。 |
| `--skip-validate` | 跳过推送前校验（不推荐）。 |

```bash
cozypkg push oci://ghcr.io/acme/hello:v1.0.0 --path ./hello-repo
```

## 发现与连接

### `cozypkg search [term]`

搜索社区包索引并列出匹配的仓库，不执行连接操作。

| 标志 | 说明 |
| --- | --- |
| `--index <location>` | 索引位置：本地目录或 `oci://` 引用（默认读取 `COZYPKG_INDEX`）。 |

```bash
cozypkg search database --index ./packages-index
```

社区索引目前尚未发布（参见[社区索引](/docs/v1.7/marketplace/publishing/#the-community-index)），因此 `--index` 暂时只能指向本地检出的索引仓库；正式索引发布后，使用 `oci://` 引用的方式完全相同。

### `cozypkg tap <oci-ref>`

注册外部仓库：为该制品创建一个 Flux `OCIRepository`，并按制品中声明的名称将携带的 `PackageSource` 资源实例化。如果 `PackageSource` 名称与核心组件（或其他已 tap 的源）冲突，会被拒绝而非覆盖；仓库内的 `ApplicationDefinition` 资源不会进行冲突比对。Flux 源的名称取自引用路径的最后两段（不含主机名），格式为 `tap-<org>-<repo>`，若该名称已被另一个不同 URL 占用同样会被拒绝。在运行 `cozypkg add` 之前不会安装任何应用。

tap 操作具备幂等性。它会先使用 `flux` CLI 拉取制品，默认校验其结构；`--skip-validate` 会跳过校验但仍会执行拉取。两种方式都不会验证制品的 cosign 签名。

| 标志 | 说明 |
| --- | --- |
| `--tag <tag>` | 要 tap 的 OCI 标签。它会覆盖引用中的标签，也会覆盖短名称通过索引解析到的版本，因此与短名称组合使用会连接到索引门禁从未审核过的版本。省略时，标签取自引用本身、短名称对应的索引条目 `version`，或默认 `latest`。 |
| `--secret <name>` | 私有仓库在 `cozy-system` 中的拉取凭据 `Secret` 名称。该设置不会自动保留：后续 tap 若省略此标志，将会从源中移除该凭据引用。 |
| `--index <location>` | 用于解析短名称的索引位置（本地目录或 `oci://`；默认读取 `COZYPKG_INDEX`）。 |
| `--skip-validate` | 在 tap 前跳过制品校验。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg tap oci://ghcr.io/acme/hello:v1.0.0
```

### `cozypkg untap <packagesource-name>`

移除一个通过 tap 连接的 `PackageSource`。仅支持移除通过 tap 添加的源（带有 marketplace-tap 标签标记）；官方源会被拒绝。关联的 Flux `OCIRepository` 也会随之删除，但仅在不再有其他 `PackageSource` 引用它时执行，因此包含多个源的制品需要对每个源分别执行 untap。如果同名的 `Package` 仍处于已安装状态，除非传入 `--yes`，否则命令会拒绝执行且不删除任何内容。无论是否强制 untap，已安装的 `Package` 都不会被删除，但失去源后它会停止调谐并报告 `PackageSourceNotFound`。

| 标志 | 说明 |
| --- | --- |
| `--yes` | 即使仍有来自该源的已安装 `Package`，也强制执行 untap。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg untap acme.hello
```

## 安装与查看

### `cozypkg add [package]...`

以交互方式从 `PackageSource` 及其依赖中安装应用：命令会创建一个 `Package`，调谐器随后为该包中每个带有 `install:` 块的组件创建 HelmRelease。在脚手架模板中，带有该块的是配对的注册组件，它负责将应用加入应用目录；应用自身的 release 则会在用户部署实例时才创建。

以参数形式传入包名会走交互路径：即便只声明了一个变体也会提示选择变体，遇到特权组件时也会再次要求确认（除非设置了 `--allow-privileged`）。如果通过 `-f` 指向包含匹配 `Package` 清单的文件，则会直接创建该清单，不触发任何交互提示，也不会执行依赖解析。

| 标志 | 说明 |
| --- | --- |
| `--allow-privileged` | 安装特权组件时跳过交互式确认。 |
| `-f, --file <path>` | 从文件或目录读取 Package 清单（可重复指定）。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg add acme.hello
```

### `cozypkg del [package]...`

删除 `Package` 资源，同时级联删除所有依赖于它们的已安装 `Package`。命令会打印完整的待删除集合并提示 `[y/N]` 确认，因此需要交互式终端。既可以通过参数指定包名，也可以通过 `-f` 从文件读取。

| 标志 | 说明 |
| --- | --- |
| `-f, --file <path>` | 从文件或目录读取 Package 清单（可重复指定）。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg del acme.hello
```

### `cozypkg list`

以表格形式列出 `PackageSource` 或 `Package` 资源。

| 标志 | 说明 |
| --- | --- |
| `-i, --installed` | 列出已安装的 `Package` 资源，而非 `PackageSource` 资源。 |
| `--components` | 将各个组件分行显示。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg list --installed
```

### `cozypkg dot [package]...`

以 Graphviz DOT 格式生成 `PackageSource`（或已安装 `Package`）资源的依赖关系图。

| 标志 | 说明 |
| --- | --- |
| `-i, --installed` | 绘制已安装 `Package` 资源而非 `PackageSource` 资源的依赖图。 |
| `--components` | 显示组件级依赖关系。 |
| `-f, --file <path>` | 从文件或目录读取 Package 清单（可重复指定）。 |
| `--kubeconfig <path>` | kubeconfig 文件路径。 |

```bash
cozypkg dot | dot -Tsvg > packages.svg
```
