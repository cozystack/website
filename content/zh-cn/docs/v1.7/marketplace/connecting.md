---
title: 连接仓库
linkTitle: 连接
description: 在 Cozystack 集群上发现、连接、安装和断开外部应用仓库。
weight: 20
source_digest: sha256:837313693ee61944a3678b34689cf991cfe4d19ac7ecfd36e6e14431bc5c83b7
l10n: mt
translation_review: auto-reviewed
---

本指南面向**运维人员**——负责连接外部仓库并安装其中应用的集群管理员。内容涵盖发现仓库、通过 CLI 或控制面板连接仓库、安装应用以及断开连接。

关于发布者一侧的流程（打包和推送仓库），请参阅[发布仓库](/docs/v1.7/marketplace/publishing/)。

## 前置条件

- `cozypkg` CLI（参见[安装 cozypkg](/docs/v1.7/install/cozystack/kubernetes-distribution/#2-install-cozypkg)）以及目标集群的 kubeconfig。创建集群作用域资源需要 `cluster-admin` 权限。
- `PATH` 中可用的 `flux` CLI。`cozypkg tap` 在集群上创建任何资源之前，会先将制品拉取到本机，这一步需要调用 `flux pull artifact`。`--skip-validate` 仅跳过校验而不会跳过拉取，因此无论如何都需要 `flux`。
- 包含应用市场功能的 Cozystack 版本。无需手动开启开关：`taps` API 和 tap 实例化器默认始终可用。

{{% warning %}}

从已连接仓库安装应用会在你的管理集群中运行其 chart（仅执行 tap 不会安装任何内容）。只应连接你信任的来源，或收录在具备签名校验门禁的精选索引中的仓库。请参阅[信任模型](/docs/v1.7/marketplace/#trust-model)。

{{% /warning %}}

## 发现仓库

`cozypkg search` 用于查询社区索引并列出匹配的仓库，但不会连接它们。通过 `--index` 或 `COZYPKG_INDEX` 环境变量指定索引位置（本地目录或 `oci://` 引用）：

```bash
export COZYPKG_INDEX=oci://ghcr.io/cozystack/packages-index:latest
cozypkg search database
```

社区索引目前尚未发布（参见[发布仓库](/docs/v1.7/marketplace/publishing/#the-community-index)），因此上面的 `oci://` 引用仅为示例。在正式索引发布之前，请将 `--index` 指向本地检出的索引仓库。

## 通过 CLI 连接

`cozypkg tap` 用于注册已发布的仓库。它会创建一个指向该制品的 Flux `OCIRepository`，并按制品中声明的名称将包含的 `PackageSource` 资源实例化。如果名称与核心组件或其他已连接仓库冲突，tap 会被拒绝而非覆盖原有资源。系统仅比对 `PackageSource` 名称，不检查仓库注册的 `ApplicationDefinition` 资源。此时尚未安装任何应用：

```bash
cozypkg tap oci://ghcr.io/acme/hello:v1.0.0
```

Flux 源的名称取自引用路径的最后两段，格式为 `tap-<org>-<repo>`，不包含镜像仓库主机名。如果推导出的名称已存在且指向不同的 URL，同样会被拒绝。当两个不同镜像仓库托管相同路径的仓库时（例如做镜像同步时）就会产生此类冲突：请先对前者执行 untap，再将同一路径指向后者。

只有当你重复提供首次 tap 使用的全部标志时，重新 tap 同一个仓库才是安全的。tap 是整体替换而非增量合并：它会根据本次调用的标志构建并应用整个 `OCIRepository`，因此后续执行时遗漏的任何标志都会从源中移除。`--secret` 尤其容易踩坑：对私有仓库重新 tap 时如果漏掉 `--secret`，拉取凭据会被清除；但该命令本身仍会报告成功（因为它在本机的拉取使用的是你的本地登录凭据），故障直到之后集群无法拉取时才会显现。每次对同一仓库执行 tap 时，都请完整保留所有标志。

使用 `--tag` 可将直接 `oci://` tap 切换到新版本；使用 `--skip-validate` 可在 tap 前跳过制品结构校验（不推荐）。

如果仓库已收录在索引中，可以通过短名称直接 tap，由索引解析具体引用：

```bash
cozypkg tap acme.hello --index "$COZYPKG_INDEX"
```

短名称会解析到条目中记录的 `version`，即通过索引门禁校验并验证过签名的版本。请勿在短名称 tap 中附加 `--tag`：该标志会覆盖解析出的版本，导致你连接到门禁从未审核过的版本。要将通过索引连接的 tap 升级到新版本，请在条目更新后的新 `version` 合并后重新运行短名称 tap。

### 私有仓库

私有仓库会被拉取两次，且两次拉取各自独立认证。

第一次拉取发生在你的本机，即 `cozypkg tap` 通过 `flux` CLI 拉取制品时。它使用本机已有的镜像仓库凭据，因此在 tap 之前请先登录，否则 tap 会在创建任何资源前失败：

```bash
docker login ghcr.io
```

随后，集群会自行拉取同一制品。为此，需要在 `cozy-system` 命名空间中预先创建一个拉取凭据 `Secret`，并在 tap 时通过 `--secret` 指定。Cozystack 会将其挂载为 `OCIRepository` 的 `secretRef`；该 Secret 仅用于集群侧拉取，`cozypkg` 本身从不读取它：

```bash
printf 'Registry token: '
read -rs REGISTRY_TOKEN
echo

kubectl create secret docker-registry acme-pull \
  --namespace cozy-system \
  --docker-server=ghcr.io \
  --docker-username=<user> \
  --docker-password="$REGISTRY_TOKEN"

unset REGISTRY_TOKEN

cozypkg tap oci://ghcr.io/acme/hello:v1.0.0 --secret acme-pull
```

从交互提示读取令牌可以避免其落入 shell 历史记录，但在 `kubectl` 运行期间它仍会出现在进程列表中；如果对此敏感，请自行编写 `dockerconfigjson` 文件并通过 `--from-file` 创建 `Secret`。

`--secret` 不是一次性配置。之后每次对同一仓库执行 tap（包括使用 `--tag` 升级版本）时都必须再次传入，并在事后检查源配置：

```bash
kubectl get ocirepositories --namespace cozy-system \
  --selector apps.cozystack.io/marketplace-tap=true \
  --output custom-columns=NAME:.metadata.name,URL:.spec.url,SECRET:.spec.secretRef.name
```

如果私有仓库对应的 `SECRET` 列显示为 `<none>`，说明凭据已被清除；重新带上 `--secret` 执行一次 tap 即可恢复。

## 通过控制面板连接

控制面板中的“Repositories”视图由 `Tap` 资源驱动，无需使用 CLI 即可完成相同流程。打开 **Admin** → **Administration** → **Repositories**，选择 **Connect**，填写 `oci://` 引用；如果是私有仓库，再填入位于 `cozy-system` 中的拉取凭据 `Secret` 名称。已连接的仓库会附带状态列出；仍在连接中或因名称冲突被阻塞的仓库会在此处显示对应消息，你也可以在同一视图中断开已连接的仓库。

与 CLI 相比有两点区别：第一，控制面板会跳过 `cozypkg tap` 执行的结构校验，因此包含损坏 chart 的仓库也能顺利连接，直到之后安装其中的应用时才会失败。第二，控制面板中的连接仅记录意图：该调用会写入 Flux 源并立即返回 `connecting`，随后集群在后台拉取制品、对照源检查摘要、读取 `PackageSource` 资源并执行同样的名称冲突检查。因此，无法访问的引用会先被接受，而不是像 CLI 那样当场拒绝；最终结果会以状态形式显示在视图中，且在该流程完成前 `cozypkg list` 不会显示该源。

## 安装应用

仓库连接完成后，使用 `cozypkg add` 并指定已实例化的 `PackageSource` 名称即可安装其中的应用。已 tap 的仓库会保留其声明的名称，因此请先运行 `cozypkg list` 确认准确名称：

```bash
cozypkg list
cozypkg add acme.hello
```

`cozypkg add` 会为指定的 `PackageSource` 创建一个 `Package`，同时为其所依赖且尚未安装的所有源分别创建 `Package`。随后，调谐器会为每个包含 `install:` 块的组件创建 HelmRelease，配对的注册 chart 正是通过这种方式将应用发布到应用目录中的。`add` 需要交互式终端：即便某个 `PackageSource` 只声明了一个变体，它也会询问要安装哪个变体；当包含特权组件时还会再次请求确认。`--allow-privileged` 可跳过第二个确认，但没有任何标志能跳过第一个。如需在无终端环境下安装，请自行编写 `Package` 清单并通过 `-f` 传入，这会直接创建该资源，跳过两次提示以及随附的依赖解析。

已安装的应用会与内置应用一起出现在控制面板目录中，平台用户可按完全相同的方式部署它们。

## 列出已连接与已安装的资源

`cozypkg list` 会显示集群上的所有 `PackageSource`，因此平台自带的 `cozystack.*` 源会与通过 tap 连接的源一起列出。使用 `--installed` 可改为查看已安装的 `Package` 资源，使用 `--components` 可将各个组件分行显示：

```bash
cozypkg list
cozypkg list --installed
```

## 断开连接

断开连接分为两个独立步骤，与连接的两个步骤相对应。

首先使用 `cozypkg del` 删除已安装的应用。它会删除指定的 `Package` 及其资源，并连带删除所有依赖于它的已安装 `Package`：命令会完整打印待删除集合（将用户指定的包与被依赖的包分开显示），并在实际删除前要求确认。已连接的源保持不变：

```bash
cozypkg del acme.hello
```

然后使用 `cozypkg untap` 移除源本身。它会删除通过 tap 连接的 `PackageSource`（通过 `apps.cozystack.io/marketplace-tap` 标记标签识别，而非名称前缀），并拒绝移除官方源。如果同名的 `Package` 仍处于已安装状态，命令会拒绝执行且不删除任何内容；传入 `--yes` 可强制执行 untap（对应的 `Package` 将保留在已安装状态）：

```bash
cozypkg untap acme.hello
```

只有当不再有任何其他 `PackageSource` 引用该 Flux `OCIRepository` 时，它才会被移除。因此，对于包含多个 `PackageSource` 资源的制品，请逐一执行 untap；共享的源会在最后一个被移除时一并删除。

请尽快完成这一系列 untap 操作。在最后一个 `PackageSource` 被移除之前，源仍会按同步周期运行；如果中途有新版本到达，它会重新实例化制品携带的所有资源，把刚才已经 untap 的源重新恢复出来。

在控制面板的“Repositories”视图中断开已连接的仓库遵循相同规则：它会移除指定的 `PackageSource`，仅在没有其他 `PackageSource` 引用时才删除 Flux 源。该操作不会删除已安装的应用，且与 `cozypkg untap` 不同，即使该源仍有已安装的 `Package`，它也不会暂停询问。

源被移除后，留存的已安装应用并不会维持原状继续受管：其 `Package` 会进入 `Ready=False` 状态并报告 `PackageSourceNotFound`，同时停止调谐，此后该 release 将产生配置漂移。如果你确实要移除它，请运行 `cozypkg del`；如需恢复源，请重新 tap 该仓库。
