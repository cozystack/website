---
title: ApplicationDefinition 参考
linkTitle: ApplicationDefinition
description: ApplicationDefinition 资源如何描述应用类型，以及如何在客户端代码中查找它们
weight: 15
source_digest: sha256:c6ee721475039e54b30d2811b67a3d92578c5dc4a2385e1f7ebf5486c540894d
l10n: mt
translation_review: auto-reviewed
---

## 概述 {#overview}

`ApplicationDefinition`（`applicationdefinitions.cozystack.io/v1alpha1`）是一个集群作用域的 CRD，用于描述平台暴露的每一种应用类型。每个定义都声明了租户在聚合 API 中使用的 Kubernetes kind（`spec.application.kind`）、用于渲染控制面板表单并校验用户输入的 OpenAPI schema（`spec.application.openAPISchema`），以及分类、图标和显示名称等控制面板元数据（`spec.dashboard`）。

聚合 API 服务器（`cozystack-api`）会**在启动时一次性**列出所有 `ApplicationDefinition`，并在 `apps.cozystack.io/v1alpha1` 下注册对应的资源。API 服务器运行期间，面向租户的 kind 集合不会发生变化——新增、删除或重命名 `ApplicationDefinition` 仅在 `cozystack-api` 重启后生效。

随 Cozystack 一同发布的专用控制器（`applicationdefinition-controller`）会监听 `ApplicationDefinition` 并自动触发该重启：每当定义集合发生变化时，控制器会计算已排序定义的 SHA-256 校验和，并将其写入 `cozy-system/cozystack-api` Deployment 的 Pod 模板注解 `cozystack.io/config-hash` 中，随后 Kubernetes 会将其调谐为一次滚动重启。事件会在较短时间窗口内进行防抖处理，若校验和未变化则会跳过重启。运维人员无需手动执行 `kubectl rollout restart`。

当用户通过控制面板、`kubectl` 或 Go 客户端创建 `Postgres` CR 时，聚合层会将其转换为使用该定义所引用 chart 的 Flux `HelmRelease`。

## 命名规范

`ApplicationDefinition` 使用两套相互独立的命名风格。每个定义都会显式指定这两套名称，它们之间**不能通过任何字符串转换推导得出**：

| 字段 | 风格 | 示例（虚拟机实例） | 示例（虚拟机磁盘） | 示例（TCP 负载均衡器） |
| --- | --- | --- | --- | --- |
| `metadata.name` | 小写加连字符 | `vm-instance` | `vm-disk` | `tcp-balancer` |
| `spec.application.kind` | 驼峰命名，保留缩写大写 | `VMInstance` | `VMDisk` | `TCPBalancer` |
| `spec.application.singular` | 全小写，无连字符 | `vminstance` | `vmdisk` | `tcpbalancer` |
| `spec.application.plural` | 全小写，无连字符 | `vminstances` | `vmdisks` | `tcpbalancers` |

请注意，`metadata.name` 并非 `spec.application.kind` 的函数。连字符的位置（`tcp-balancer`、`vm-disk`、`vm-instance`）以及 `singular`/`plural` 中不含连字符（`tcpbalancer`、`vmdisk`、`vminstance`）均为各个应用各自选定的约定，而非统一算法的输出结果。`strings.ToLower(kind)` 得到的是 `vminstance`，它匹配 `spec.application.singular`，但**不匹配** `metadata.name`。因此，直接按小写 kind 进行查找会失败：

```bash
# The aggregated API resource uses the lowercased plural:
$ kubectl get vminstances --namespace tenant-demo
NAME       READY   AGE   VERSION
frontend   True    2m    1.2.0

# But the ApplicationDefinition that backs it is stored under a different name:
$ kubectl get applicationdefinition vminstance
Error from server (NotFound): applicationdefinitions.cozystack.io "vminstance" not found

$ kubectl get applicationdefinition vm-instance
NAME          AGE
vm-instance   14d
```

带有缩写的名称让这种差异更加明显：`TCPBalancer`、`VMInstance` 和 `VMDisk` 在聚合资源名中全部转为小写且无分隔符（`tcpbalancers`、`vminstances`、`vmdisks`），但在 CRD 名称中则保留了连字符（`tcp-balancer`、`vm-instance`、`vm-disk`）。

## 推荐查找模式

需要解析 Cozystack kind 的客户端代码——例如从 HelmRelease 标签获取到 `VMInstance` 并希望渲染对应表单的控制面板——应该**列出所有 `ApplicationDefinition` 并按 `spec.application.kind` 过滤**，而不是尝试用小写 kind 直接执行 `Get`。定义集合的规模很小（几十条）且很少变动，因此这种模式开销低且非常稳定。返回整个匹配对象后，下游调用方即可直接读取 `spec.application.openAPISchema`、`spec.dashboard` 或其他任意字段，无需发起第二次 API 请求。

在使用以下组名和资源名前，请先在你的集群中确认它们：

```bash
$ kubectl api-resources | grep applicationdefinition
applicationdefinitions                                cozystack.io/v1alpha1                  false        ApplicationDefinition
```

输出行的 `NAME` 列应显示 `applicationdefinitions`，`APIVERSION` 列为 `cozystack.io/v1alpha1`，`NAMESPACED` 列为 `false`（该资源为集群作用域），`KIND` 列为 `ApplicationDefinition`。如果你的集群上组名不同，请相应调整示例中的 `GroupVersionResource`。

```go
import (
    "context"
    "fmt"

    metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
    "k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
    "k8s.io/apimachinery/pkg/runtime/schema"
    "k8s.io/client-go/dynamic"
)

// findByKind returns the ApplicationDefinition whose spec.application.kind
// matches the requested kind, or an error if no match is found. The caller
// gets the full object, so fields such as spec.application.openAPISchema
// are available without a second API round trip.
func findByKind(ctx context.Context, client dynamic.Interface, kind string) (*unstructured.Unstructured, error) {
    if kind == "" {
        return nil, fmt.Errorf("kind must not be empty")
    }

    gvr := schema.GroupVersionResource{
        Group:    "cozystack.io",
        Version:  "v1alpha1",
        Resource: "applicationdefinitions",
    }

    // The set of ApplicationDefinitions on a Cozystack cluster is small
    // (on the order of tens), so a single unpaginated List is sufficient.
    // If you adapt this helper for a larger catalog, set ListOptions.Limit
    // and loop on the continue token to avoid silent truncation.
    list, err := client.Resource(gvr).List(ctx, metav1.ListOptions{})
    if err != nil {
        return nil, fmt.Errorf("list %s/%s/%s: %w",
            gvr.Group, gvr.Version, gvr.Resource, err)
    }
    for i := range list.Items {
        specKind, found, err := unstructured.NestedString(
            list.Items[i].Object, "spec", "application", "kind")
        if err != nil || !found {
            // Skip definitions with missing or non-string kind so the
            // iteration does not match a malformed entry.
            continue
        }
        if specKind == kind {
            return &list.Items[i], nil
        }
    }
    // Include the GVR in the error so a wrong group (for example after a
    // CRD rename) is distinguishable from a genuine "no such kind".
    return nil, fmt.Errorf("no ApplicationDefinition with spec.application.kind %q found under %s/%s/%s",
        kind, gvr.Group, gvr.Version, gvr.Resource)
}
```

尽管通过聚合 API 暴露的 `ApplicationDefinition` 集合在 `cozystack-api` 启动时即已固定（参见[概述](#overview)），底层 CRD 仍可在运行时编辑：管理员可以调整现有定义上的 `spec.application.openAPISchema` 或 `spec.dashboard`，或者添加新的 kind——随后 `applicationdefinition-controller` 会触发 `cozystack-api` 的滚动重启，无需人工干预即可使变更通过聚合 API 对外生效。因此，客户端的缓存策略应取决于其自身的生命周期：

- **短生命周期进程**（CLI 工具、一次性脚本、无服务器函数）可以在整个进程生命周期内安全缓存 `findByKind` 的结果。
- **长生命周期进程**（控制面板、控制器、Operator）应根据运维人员编辑 schema 的频率定期重新列出 `ApplicationDefinition`——通常每隔几分钟刷新一次即可。定义很少变化，因此无需引入 watch 的复杂度。新创建的 `ApplicationDefinition` 会在控制器触发的 `cozystack-api` 滚动重启完成后，很快即可通过聚合 API 访问。

{{% alert color="info" %}}
小写复数形式（`vminstances`、`vmdisks`）**确实**是 `apps.cozystack.io/v1alpha1` 下租户侧资源的正确名称。只有 `applicationdefinitions.cozystack.io` CRD 使用带连字符的形式。
{{% /alert %}}

## 参见

- [Cozystack API 概述](/docs/v1.7/cozystack-api/)——使用 `kubectl`、Terraform 和 Go 客户端操作租户侧资源。
- [Go 类型](/docs/v1.7/cozystack-api/go-types/)——面向 `apps.cozystack.io/v1alpha1` 资源的强类型 Go 客户端。
