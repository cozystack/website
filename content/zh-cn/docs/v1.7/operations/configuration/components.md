---
title: Cozystack 组件参考
linkTitle: 组件
description: Cozystack 组件完整参考。
weight: 30
aliases:
- /docs/v1.7/install/cozystack/components
source_digest: sha256:b518ac8a5fb89512ad2b4862fedc0d596aa8703f064d8ddc89e6c34c8dd2d445
l10n: mt
translation_review: auto-reviewed
---

### 覆盖组件参数 {#overwriting-component-parameters}

你可能需要覆盖组件的特定选项。
为此，请修改对应的 Package 资源并在 `spec.components` 部分指定配置值。配置值的结构与 Cozystack 仓库中对应系统 Chart 的 [values.yaml](https://github.com/cozystack/cozystack/tree/main/packages/system) 一致。

例如，如需为 MetalLB 启用 FRR-K8s 模式，请查阅其 [values.yaml](https://github.com/cozystack/cozystack/blob/main/packages/system/metallb/values.yaml) 了解可用参数，然后修改 `cozystack.metallb` Package：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.metallb
  namespace: cozy-system
spec:
  variant: default
  components:
    metallb:
      values:
        metallb:
          frrk8s:
            enabled: true
```

### 启用与禁用组件 {#enabling-and-disabling-components}

Bundle 中包含需要显式启用（纳入）到安装中的可选组件。
另一方面，对于不需要的常规 bundle 组件，也可以将其禁用（排除）出安装。

在平台 Package 的 values 中使用 `bundles.enabledPackages` 和 `bundles.disabledPackages`。
这些列表中的每一项都是以 `cozystack.` 为前缀的完整名称（例如 `cozystack.metallb`、`cozystack.hetzner-robotlb`、`cozystack.nfs-driver`）。编辑平台 Package 前，请运行 `kubectl get packagesource` 查看集群中可用的确切名称。`kubectl get package` 仅适用于查询 `disabledPackages`，因为可选组件在加入 `enabledPackages` 之前不会存在对应的 Package 对象。

例如，[在 Hetzner 上安装 Cozystack](/docs/v1.7/install/providers/hetzner/) 需要将默认的负载均衡器 MetalLB 替换为专为 Hetzner 打造的 RobotLB：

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
          disabledPackages:
            - cozystack.metallb
          enabledPackages:
            - cozystack.hetzner-robotlb
        # rest of the config
```

禁用组件必须在安装 Cozystack 之前完成。
更新配置并添加 `disabledPackages` 并不会自动移除已经安装的组件。
移除已安装的组件需要分两步操作。先按上述方式将其名称加入平台 Package 的 `disabledPackages`，再等待 Operator 将该修改同步到位。同步完成后，该名称会出现在以下命令的输出中：

```bash
kubectl get helmrelease cozystack-platform --namespace cozy-system \
  --output jsonpath='{.spec.values.bundles.disabledPackages}'
```

随后删除该 Package 对象。

{{% alert title="警告" color="warning" %}}
删除 Package 会卸载该组件的 Helm release，其销毁范围远不止工作负载。凡是 Chart 作为常规模板渲染且未带有 `helm.sh/resource-policy: keep` 注解的资源都会随发布一同被删除，包括 CRD 和命名空间，同时 Kubernetes 还会删除这些 CRD 类型的所有自定义资源。除该注解外，还有另一重保护机制：自 v1.5.0 起，平台安装了 ValidatingAdmissionPolicy，会拒绝删除任何带有 `platform.cozystack.io/no-delete: "true"` 标签的对象，多个组件 Chart 渲染的对象都带有此标签；运行 `kubectl get <kind> --all-namespaces --selector platform.cozystack.io/no-delete=true` 可列出指定类型的受保护对象。只要有一处被拒绝，整个卸载就会失败：Helm 会先删除能删除的部分随后报错退出，控制器则保留 finalizer 并不断重试，导致 HelmRelease 卡在删除中且下方的等待命令超时。移除该标签意味着将对象交由卸载流程删除（这正是该保护机制的意义所在），且必须移除该发布中所有带此标签对象的标签：例如 `cozystack.cert-manager` 的 `cert-manager-issuers` 发布为三个 ClusterIssuer 打了标签，只移除其中一个仍会因另外两个导致卸载失败。移除命令为 `kubectl label <kind> <name> --namespace <ns> platform.cozystack.io/no-delete-`（集群级资源省略 `--namespace`）。操作前请慎重权衡后果：`cozystack.cozystack-basics` 为 `tenant-root` 命名空间和 `tenant-root` HelmRelease 这两个对象打了标签，其中只有命名空间会被卸载删除（因为 HelmRelease 同时带有 keep 注解），移除该命名空间的标签意味着卸载会删除根租户及其中的所有应用；移除 `cozystack.metallb` 会删除 MetalLB Chart（含子 Chart）打包的所有 CRD 及全集群中对应的所有自定义资源；移除 `cozystack.cozystack-basics` 会删除 `cozy-public` 命名空间及其中的所有内容。请务必先备份所有仍需保留的数据。
{{% /alert %}}

组件安装目标命名空间是个例外：该命名空间由 Operator 自身在组件发布之外独立创建且不带 ownerReference，因此卸载发布时不会将其删除。

删除 Package 前，请先列出它所拥有的所有发布。Operator 会为每个生成的 HelmRelease 打上所属 Package 名称的标签，一个 Package 可能拥有多个发布：

```bash
kubectl get helmrelease --all-namespaces --selector cozystack.io/package=<package-name> \
  --output custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,SUSPENDED:.spec.suspend'
```

继续之前，请取消所有显示为 `true` 的发布的 `spec.suspend`。对于处于挂起状态的 HelmRelease，Flux 会跳过卸载并直接移除自身的 finalizer，导致发布消失但所安装的所有资源残留在集群中且无人管理。

```bash
kubectl delete package.cozystack.io <package-name>
```

Package 上没有任何 finalizer，因此该命令会在对象删除后立即返回，而它触发的卸载会在后台继续进行。请对上述列表中的每个发布执行等待命令，以确认销毁操作已完成：

```bash
kubectl wait --for=delete helmrelease/<name> --namespace <namespace> --timeout=10m
```

对于原本就不存在的名称，`kubectl wait --for=delete` 也会静默返回 0，且不会区分是“从未存在”还是“已观察到删除”，因此请直接从上一步的输出中取值，切勿凭空猜测。wait 返回仅代表 HelmRelease 对象已消失，并不代表卸载过程一定执行过。

如果在平台 values 仍会渲染该 Package 的情况下将其删除，下一次平台升级会重新创建它，相当于从上层撤销了此次移除操作。删除时不会有任何提示：命令照常成功，而 Package 会在下次平台升级时重新出现。

`kubectl delete hr` 并非轻量级替代方案。删除未挂起的 HelmRelease 时，Flux 同样会执行卸载，从而销毁相同的 CRD 和自定义资源，随后 Package 会重新创建 HelmRelease 并重装 Chart：工作负载会恢复，但自定义资源不会。如果你曾运行过此命令，那些自定义资源就已经丢失，只能从你自己的清单或备份中重建。
