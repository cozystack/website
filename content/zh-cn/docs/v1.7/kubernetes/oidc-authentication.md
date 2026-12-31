---
title: 为 kubectl 配置 OIDC 认证
linkTitle: OIDC 认证
description: 通过按集群隔离的受众（audience），为租户用户提供基于独立身份的托管 Kubernetes 集群 kubectl 访问。
weight: 45
source_digest: sha256:a778bd3a6bdfd247ef399a6de6fb72356078b7bd931b837bf52ccaca28b4ac72
l10n: mt
translation_review: auto-reviewed
---

租户（Tenant）Kubernetes 集群可以通过 OIDC 对 `kubectl` 用户进行认证，而无需共享静态管理员 kubeconfig。每位用户都将拥有独立的身份、按用户记录的审计日志以及可通过禁用账号撤销的 RBAC 权限，而不再需要轮换共享证书。

该身份模型刻意采用**按集群隔离**而非按租户隔离：每个租户 Kubernetes 集群都有自己的 OIDC 受众（audience），为集群 A 签发的令牌会被集群 B 的 apiserver 拒绝。这让你无需为每个租户配置独立的 Keycloak realm 即可实现跨集群隔离。完整的设计说明（为何选择按集群受众而非按租户 realm、与 Keycloak Organizations 的关系以及自带 OIDC 的形态）请参阅[设计提案](https://github.com/cozystack/community/pull/24)。

{{% alert color="info" %}}
无论是否启用 OIDC，租户命名空间中的静态 `kubernetes-<cluster>-admin-kubeconfig` Secret 均会保留，作为应急访问（break-glass）通道。
{{% /alert %}}

## 模式

通过 `spec.oidc.mode` 选择身份源：

- **`None`**——默认值。不启用 OIDC，仅静态管理员 kubeconfig 可用。现有集群的渲染结果与之前完全一致。
- **`System`**——通过按集群创建的公开客户端（public client）和受众绑定，信任平台 Keycloak realm（默认为 `cozy`，通过 `authentication.oidc.realmName` 设置）。用户为 Cozystack 平台管理员已在该 realm 中配置好的账号，租户无需自行维护用户目录。
- **`CustomConfig`**——直接信任租户自行提供的签发方（自带 IdP，如 Okta、Auth0 或客户自建的 Keycloak）。链路中不经过 `cozy`。

## 启用 OIDC——`System` 模式

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: prod
  namespace: tenant-acme
spec:
  oidc:
    mode: System
    users:
      - email: alice@acme.example
        role: admin      # binds to ClusterRole/cluster-admin
      - email: bob@acme.example
        role: view       # binds to ClusterRole/view
  # ...
```

Cozystack 会自动创建以下资源：

- 在 `cozy` realm 中创建按集群隔离的 `KeycloakClient`，其 `clientId` 设为 `<namespace>-kubernetes-<cluster-name>`（对应上述 CR 为 `tenant-acme-kubernetes-prod`），启用 `public: true`、强制 PKCE，并将重定向 URI 锁定为 `localhost:8000` 和 `localhost:18000`（`kubectl oidc-login` 的默认值）。
- 创建按集群隔离的 `KeycloakClientScope`，其受众映射器（audience mapper）将令牌的 `aud` 声明锁定为同一个 `clientId`。
- 在租户 kube-apiserver 上配置结构化的 `AuthenticationConfiguration`（`apiserver.config.k8s.io/v1beta1`），指向 `cozy` 签发方和该集群专属受众。
- 为 `users[]` 中的每个条目在租户集群内创建一个 `ClusterRoleBinding`——`admin` → `cluster-admin`，`view` → `view`。Chart 会使用你填写的 `users[].email` 作为 `User:` 主体，并与令牌中的 `email` 声明进行匹配。

从 `users[]` 中移除用户后，对应的 `ClusterRoleBinding` 会在下次调谐时自动清理。

### 前置条件

`System` 模式依赖平台级 OIDC 功能（Cozystack 平台 values 中的 `authentication.oidc.enabled`）。如果该开关关闭，Chart 会在渲染时直接报错并给出明确提示。请联系 Cozystack 平台管理员启用该功能，或改用 `CustomConfig`。

## 启用 OIDC——`CustomConfig` 模式

自带签发方支持两种配置方式，二者**互斥**：

```yaml
spec:
  oidc:
    mode: CustomConfig
    customConfig:
      config: |
        apiVersion: apiserver.config.k8s.io/v1beta1
        kind: AuthenticationConfiguration
        jwt:
        - issuer:
            url: https://idp.acme.example
            certificateAuthority: |
              -----BEGIN CERTIFICATE-----
              ...
              -----END CERTIFICATE-----
            audiences:
            - cozystack-prod
          claimMappings:
            username:
              claim: email
              prefix: ""
            groups:
              claim: groups
              prefix: ""
    users:
      - email: alice@acme.example
        role: admin
```

或者引用租户命名空间中已有的 Secret（由你单独创建，例如托管在自己的 GitOps 仓库中，从而无需把 `AuthenticationConfiguration` 写在 `Kubernetes` CR 里）：

```yaml
spec:
  oidc:
    mode: CustomConfig
    customConfig:
      secretRef:
        name: acme-byo-authn-config      # Secret with a `config.yaml` key holding the AuthenticationConfiguration
```

同时设置 `config` 和 `secretRef.name`（或两者都不设置）会导致渲染失败。在 `CustomConfig` 模式下，不会在 `cozy` 中创建任何 Keycloak 对象，租户 apiserver 直接信任租户提供的签发方。

请确保你的自带签发方在 JWT 中包含 `email` 声明。所有符合规范的 OIDC 提供方在客户端请求 `email` 作用域时都会返回该声明。如果你分发的是手工编写的 kubeconfig 而非 Chart 自动生成的版本，请记得在 `kubectl oidc-login` 的 exec 配置块中加入 `--oidc-extra-scope=email`。

## 获取 kubeconfig

在 `System` 模式下，Cozystack 会将即用型 kubeconfig 写入租户命名空间（即 `Kubernetes` 资源所在的命名空间）中的 `kubernetes-<cluster>-oidc-kubeconfig` Secret。它与管理员 kubeconfig 一并展示在控制台中，也可以直接提取：

```shell
kubectl --namespace tenant-acme get secret kubernetes-prod-oidc-kubeconfig \
  --output=jsonpath='{.data.kubeconfig}' | base64 -d > prod.kubeconfig
```

该文件包含租户 CA（在调谐时从 Kamaji 签发的管理员 kubeconfig 中提取）、外部 apiserver URL 以及已绑定到该集群客户端的 `kubectl oidc-login` exec 配置块。

在 `CustomConfig` 模式下不会生成 kubeconfig Secret——你需要根据自己的 IdP 配置另行分发 OIDC kubeconfig。

## 登录

首次使用时安装 `oidc-login` kubectl 插件：

```shell
kubectl krew install oidc-login
```

然后使用 OIDC kubeconfig——首次请求会触发浏览器登录流程：

```shell
kubectl --kubeconfig prod.kubeconfig get pods --all-namespaces
```

`kubectl oidc-login` 会在 `localhost:8000`（若不可用则回退到 `localhost:18000`）打开 Keycloak 登录页面，获取令牌并在本地缓存。在令牌过期前，后续调用都将静默完成。

## 聚合 API 服务器

对用户完成认证只走了路径的一半。当请求落到聚合 API 服务器（由扩展服务器而非核心 apiserver 支撑的 `APIService`）时，请求会经由聚合层转发，并由聚合层通过请求头传递调用方身份。UID 通过 `X-Remote-Uid` 传递，只要 `RemoteRequestHeaderUID` 特性门控开启，聚合层就会发送该请求头；而扩展服务器只有在租户 kube-apiserver 已在 `extension-apiserver-authentication` ConfigMap 的 `requestheader-uid-headers` 键中发布该请求头时才会信任它。缺少该键时，扩展服务器会忽略该请求头，并将请求视作调用方没有 UID 来处理，尽管直接访问核心 apiserver 的 `kubectl` 一切正常。对端任何读取 UID 的组件（鉴权器或审计记录）都会看到空值。

在这一跳传递 UID 是聚合层的属性，而非 OIDC 独有：无论采用何种方式认证的调用方都会以同样的方式丢失 UID。不过，Chart 仅在 `spec.oidc.mode` 不为 `None` 时才会渲染该请求头标志，以将变更影响面限制在主动启用新特性的集群中。因此，从未离开过 `mode: None` 的集群在扩展服务器处依然会丢失 UID。

需要明确这能惠及哪些主体。该标志仅负责转发调用方已有的 UID，并不会凭空生成一个。ServiceAccount 令牌以及其他设置了 UID 的身份本身就带有 UID，启用后它们在聚合转发环节即可正常工作。而 OIDC 用户只有在配置了声明映射时才会获得 UID：在 `spec.oidc.mode: System` 下，Chart 生成的 AuthenticationConfiguration 会将 `uid` 映射到 `sub` 声明（即 Keycloak 账号 UUID），使这些用户能够以稳定的标识符到达聚合 API 服务器。选择 `sub` 而非用户名声明，是因为平台 realm 允许用户修改 `email` 地址，而主体标识保持不变。在 `CustomConfig` 模式下，配置完全由你掌控：映射了 `uid`，请求头就会传递你映射的值；若未映射，上游会解析出空 UID（`plugin/pkg/authenticator/token/oidc/oidc.go` 中的 `getUID`，参考版本 v0.35.0），请求头也就无值可传。

对于在该映射引入前就已运行的集群，这些用户将从原本没有 UID 变为拥有 UID。租户（Tenant）RBAC 不会受影响——角色绑定始终匹配用户名或用户组，从不匹配 UID——但租户 apiserver 上的审计记录现在会包含 `user.uid`，`kubectl auth whoami` 会显示它，且租户内原本读到空值的准入 Webhook 或扩展服务器现在会读到 `sub`。

当 `spec.oidc.mode` 不为 `None` 且未触发下文所述的阻止条件时，Chart 会在 `--authentication-config` 之外同时渲染用于发布该请求头的标志：

| `spec.version` | 渲染结果 |
| --- | --- |
| `v1.31` | 不渲染——上游尚无此标志，未知标志会导致 apiserver 无法启动 |
| `v1.32` | 不渲染——`RemoteRequestHeaderUID` 为 alpha 且默认关闭，门控关闭时 apiserver 会拒绝该标志 |
| `v1.33` 及更新版本 | `--requestheader-uid-headers=X-Remote-Uid` |

Chart 自身从不渲染 `--feature-gates`。从 `v1.33` 起，`RemoteRequestHeaderUID` 进入 beta 并默认开启，因此 apiserver 只需要请求头标志即可。在 `v1.32` 上，Chart 不会代你开启 alpha 门控，因此聚合 API 服务器在该版本上看不到调用方的 UID；如果你需要在 `v1.32` 上启用它，请自行在 `controlPlane.apiServer.extraArgs` 中同时写入 `--feature-gates=RemoteRequestHeaderUID=true` 和 `--requestheader-uid-headers=X-Remote-Uid`，Chart 会原样透传。

上表中的版本指的是生效版本，而非镜像标签。`controlPlane.apiServer.extraArgs` 中的 `--emulated-version` 会改变它：特性门控按模拟版本对应的版本化规范解析，因此在 `v1.35` 集群上设置 `--emulated-version=1.32` 会让 `RemoteRequestHeaderUID` 回退到 alpha 且默认关闭的状态，Chart 也会随之不再渲染该标志，表现与 `v1.32` 镜像一致。Chart 会读取值开头（可选前缀 `v` 之后）由点号分隔的数字并忽略后续内容，因此 `v1.32`、`1.32.0` 和 `1.32-rc` 都会被识别为 `1.32`。

无论 Chart 如何处理，以下两类值仍然并非无害。指定其他组件的条目（例如 `--emulated-version=wardle=1.2`）与租户 kube-apiserver 无关，但 apiserver 会以 `component not registered: wardle` 拒绝未注册的组件并导致启动失败。次版本号高于 `spec.version` 的值同样会被忽略，因为模拟版本只能向下调整生效版本，而 apiserver 会按范围而非仅按上限校验：高于自身二进制版本或低于所支持下限的值都会被拒绝，并在报错中给出可接受的范围。在这两种情况下，Chart 渲染什么都无法改变结果。

从 `v1.33` 起，无需再通过 `controlPlane.apiServer.extraArgs` 手动添加该请求头标志；已经手动添加的现有集群只要其条目能让 apiserver 正常启动，就会继续正常工作：当你的条目中已包含 `X-Remote-Uid` 时，Chart 会跳过自动添加的副本，但会拒绝渲染下文列出的非法形式。

你针对这三个标志编写的每一条参数都会传递到租户 kube-apiserver。它们都不属于租户控制平面自行设置并从 `extraArgs` 中丢弃的标志（对于那些标志，Chart 会将其迁移或直接拒绝，完整列表见 `controlPlane.apiServer.extraArgs` 的说明）。因此，如果你的条目尚未满足要求，Chart 会在一旁追加自己的条目而不会直接报错。`--requestheader-uid-headers` 是可重复标志，多次出现会合并为同一个列表，所以当你自定义的列表省略了 `X-Remote-Uid` 时，Chart 会追加第二个包含该值的条目，apiserver 会校验并集，你自定义的请求头也会与标准请求头一同生效。

Chart 不校验 kube 门控项的拼写方式。apiserver 会按组件汇总所有条目中的 `--feature-gates` 项，并拒绝在同一配置中混用无前缀和 `kube:` 前缀的 kube 组件门控；Chart 会像处理其他由 apiserver 自行校验拒绝的门控值一样将其原样透传。

如果你通过 `RemoteRequestHeaderUID=false` 或全局性的 `AllBeta=false` 有意关闭了该门控，Chart 就不会渲染请求头标志，渲染结果与该特性引入前逐字节一致。此时聚合层会继续丢弃 UID，这正是主动关闭所预期的效果。在 Kamaji 26.9.4-edge 上，添加或再次移除该关闭项无需二次编辑：租户控制平面会将 `extraArgs` 的哈希与上次保存的值对比，只要不一致就从头重建参数列表，不会残留旧配置。若将 Kamaji 回滚到更早的版本则会失去此能力：旧代码预期 `kube-apiserver.kamaji.clastix.io/args` 注解中存的是数字，读到哈希时会直接放弃处理，此后从 `extraArgs` 中移除的标志会继续残留在运行中的控制平面上，直到有人手动将该注解改回数字。

当你的自定义条目本身就会导致 kube-apiserver 无法启动时，渲染将直接失败：一种情况是 uid-headers 列表中存在去除空白后为空的元素（例如末尾多余的逗号造成的），另一种情况是同时设置了 uid-headers 列表以及关闭 `RemoteRequestHeaderUID` 的门控配置。Chart 无法挽救这两种情况，因为被 apiserver 拒绝的值来自你的配置。报错信息会直接指出修复方法，避免控制平面陷入崩溃循环。除此之外，还有几类与下文条件无关的独立拒绝情形：下文提到的 `--oidc-*` 与 `--authentication-config` 冲突（各自独立判定）；未加引号的 `--emulated-version=value` 条目中 kube 版本带有非零修订号（例如 `1.32.4`），apiserver 会以 `patch version not allowed` 拒绝；引用了租户控制平面自行设置的标志的条目（除非 Chart 将其迁移到对应字段，否则在任何 `spec.oidc.mode` 下均被拒绝，详见 `controlPlane.apiServer.extraArgs` 的说明）；以及参数列表以这三个标志之一结尾的情况——此时 apiserver 甚至可能正常启动，正是这种静默错配使它必须被拦截。

前两项校验仅在 Chart 实际需要渲染标志时运行。以下三种情形会连同请求头标志一并关闭这两项校验：生效版本为 `v1.32` 及以下、带引号的 `--emulated-version`，以及两条都指向 kube 的 `--emulated-version` 条目。在这些情形下，Chart 要么无需渲染，要么无法判断 apiserver 实际会读到什么值，因此它既不渲染也不做判断，原本会被拦截的写法就会静默放行并导致控制平面无法启动。如果希望恢复这些校验，请移除不可读的条目。将 `--feature-gates` 或 `--emulated-version` 拆分为标志与值两条独立条目同样会隐藏值，但影响面更窄，Chart 仍会保留在任何值下都必然成立的校验：空元素仍会被拒绝；在隐藏的 `--emulated-version` 后，显式的 `RemoteRequestHeaderUID=false` 与请求头条目并存仍会被拒绝（因为它在所有版本上都会关闭该门控），而全局性的 `AllBeta=false` 不会被拒绝（因为在较低的模拟版本下该门控可能为 alpha，`AllBeta` 对其不生效）；在隐藏的 `--feature-gates` 值之后，两者都不会被拒绝（因为隐藏的值可能重新打开该门控）。如果你自定义的 uid-headers 列表缺少 `X-Remote-Uid`，Chart 仍会在旁边补充自己的元素——门控开启时 apiserver 需要它，门控关闭时反正你自己的列表也会被拒绝，不会改变结果。在隐藏值之后且没有你自定义列表的情况下，Chart 根本不会渲染 `X-Remote-Uid` 条目。

除此之外，不会有任何因素阻止渲染：到达这段逻辑的其他任何 `extraArgs` 写法，要么保持原有渲染结果，要么补上请求头标志。

门控校验按照 apiserver 自身的方式解析你的条目：

- 条目元素可以指定组件，因为 `--feature-gates` 是冒号分隔的多重映射：`kube:RemoteRequestHeaderUID=false` 与 `RemoteRequestHeaderUID=false` 含义相同，而指定其他组件的元素与租户 kube-apiserver 无关，Chart 在判断 UID 门控状态时会忽略它。这仅是 Chart 的解析逻辑；apiserver 是否接受该组件仍取决于其自身的组件注册表，与上述 `--emulated-version` 相同。
- 之后逐个解析 `Name=value` 元素，去除两端空白，并按 `strconv.ParseBool` 的规则解析布尔值，因此 `1`、`t`、`T` 等价于 `true`，`0`、`f`、`F` 等价于 `false`。
- 全局设置同样生效，因为 apiserver 会将其应用于所有未显式指定的门控。`AllBeta=false` 会关闭 `RemoteRequestHeaderUID`，因此 Chart 将其视为你的主动关闭；`AllAlpha` 仅覆盖 alpha 门控，而该门控自 `v1.33` 起为 beta，因此 Chart 不读取它。
- 显式指定门控优先于全局设置：`AllBeta=false,RemoteRequestHeaderUID=true` 会使门控保持开启，无论两者先后顺序如何，显式条目始终覆盖全局条目。
- 门控名称按 apiserver 的查找方式精确比对，因此 `remoterequestheaderuid=false` 不会被视为对 `RemoteRequestHeaderUID` 的设置；apiserver 本身也会将其作为未识别门控拒绝。
- 多个 `--feature-gates` 条目共同决定门控状态，按最后出现的生效，与 apiserver 完全一致：如果后面的条目未提及该门控，前面条目的设置仍然有效。
- 值为空的条目不包含任何门控项，因此不会生效，也不会取消前面条目的设置。如果不再需要某个设置，请直接删除对应条目，而不要将其置空。

`--emulated-version` 采用累加而非覆盖机制，apiserver 会以 `duplicate version flag` 拒绝两个指定同一组件的元素。如果你编写了两条都指向 kube 的条目（无论显式指定还是省略组件名），控制平面将无法启动；此时因不存在有效的单一版本可供判断，Chart 不会渲染请求头标志。指定不同已注册组件的条目可以共存并同时生效，因此后续指定其他组件的条目不会覆盖已生效的 kube 模拟版本。

引号会阻止 Chart 解析所在条目。apiserver 会按 CSV 解析 `--requestheader-uid-headers` 和 `--emulated-version`，在读取值之前剥离外层双引号，而 Chart 不会复现这一行为。对 `--emulated-version` 而言，这会隐藏整个决策所依赖的版本号，因此 Chart 不会渲染请求头标志，行为与该标志引入前完全一致。对 `--requestheader-uid-headers` 而言，这仅意味着 Chart 无法判断该条目是否已包含 `X-Remote-Uid` 或空元素：它会直接渲染自己的元素（无论你的实际值是什么，这都是安全的），且不会因为可能误读的元素而拒绝渲染。`--feature-gates` 不按 CSV 解析，因此引号既不会被剥离也不会被理解：apiserver 会将该项作为未识别门控拒绝，读取同样文本的 Chart 也不会将其视为对 `RemoteRequestHeaderUID` 的配置。如果希望 Chart 正常解析条目，请去掉引号。

将标志和值拆写成两条列表项也会产生同样效果，原因亦然。apiserver 会将两者配对，但值位于 Chart 单独读取的另一条目中，无法关联到标志上。因此，对于 `--feature-gates` 和 `--emulated-version`，Chart 只会在你自定义的 uid-headers 列表缺少 `X-Remote-Uid` 时才补充自己的元素，如前所述。对于 `--requestheader-uid-headers`，Chart 会记录该标志已存在（供关闭校验使用），并在旁边补充自己的 `X-Remote-Uid` 条目。如果希望 Chart 读取值，请在同一条目中写成 `--flag=value`。

这种写法中只有一种排列会被 Chart 直接拒绝：这三个标志之一位于列表末尾。apiserver 会把不带值的标志与其后紧跟的参数配对，而紧跟在你条目之后的是 Chart 追加的 `--authentication-config`，导致该标志把 `--authentication-config` 吞掉。结果是 AuthenticationConfiguration 完全不会生效，具体后果取决于被哪个标志吞掉：`--requestheader-uid-headers` 会把配置文件路径当作请求头名称接受，控制平面虽能启动但所有登录都会无故失败；而 `--feature-gates` 和 `--emulated-version` 会拒绝该路径并导致 apiserver 退出。请在同一条目中直接给出标志值。将该标志提前到更靠前的位置也有效：因为 Chart 会拒绝或移出所有会被控制平面丢弃的条目，跟在它后面的你自己的条目会紧随其后传入 apiserver。

uid-headers 列表在比对时不做空白裁剪，因为 apiserver 同样不裁剪：在 apiserver 看来，`--requestheader-uid-headers=X-Remote-Uid , Other` 并不包含 `X-Remote-Uid`，因此 Chart 也不会将其视为已包含，而是补充自己的元素，从而让该配置能够正常启动。空值校验则会做空白裁剪，这同样与 apiserver 一致：在 `X-Remote-Uid, ` 中，第二个元素裁剪后为空，尽管列表中包含 `X-Remote-Uid`，apiserver 仍会以 `empty value in "requestheader-uid-headers"` 拒绝整个列表，因此 Chart 会在渲染时直接拦截这种写法。

在 `v1.31` 和 `v1.32` 上，Chart 不渲染任何 UID 标志，上述 UID 防护规则也不运行，你自定义的 uid-headers 或 `--feature-gates` 条目会原样透传。以下校验与生效版本无关，因此在这些版本上依然生效：`--oidc-*` 与 `--authentication-config` 冲突、拒绝修订号级别的 `--emulated-version`、迁移或拒绝引用租户控制平面自行设置标志的条目（详见 `controlPlane.apiServer.extraArgs` 说明），以及拒绝以这三个标志之一结尾的列表（它保护的是所有版本都会追加的 `--authentication-config`，而非 UID 标志）。在 `v1.31` 上，聚合 API 服务器无法获取调用方的 UID；在 `v1.32` 上，只能通过前文所述手动开启 alpha 门控实现。如果希望无需手动开启门控即可支持，请将集群升级到 `v1.33` 或更新版本。在 `v1.31` 上手动填写 `--requestheader-uid-headers` 无法绕过此限制——该版本不存在此标志，未知标志会导致 apiserver 无法启动。

## 关闭 OIDC

将 `spec.oidc.mode` 设回 `None`——或直接删除 `Kubernetes` 资源——会触发一次清理调谐：移除租户 apiserver 的 `--authentication-config` 标志，删除 Chart 管理的 OIDC Secret，并销毁按集群创建的 Keycloak 客户端和受众作用域。由该 Release 标记的 `ClusterRoleBindings` 也会从租户集群中移除（在预删除阶段尽力执行，因为租户 apiserver 可能已在销毁过程中）。

## 前置条件与注意事项

- **不要与旧版 `--oidc-*` 标志混用。** 如果同时设置了 `--authentication-config`（由 `spec.oidc` 注入）和任何旧版 `--oidc-*` 标志，租户 kube-apiserver 会拒绝启动。如果你此前通过 `controlPlane.apiServer.extraArgs` 手动配置了 OIDC，请先移除这些标志再启用 `spec.oidc`。Chart 在渲染失败时会给出指向此迁移说明的提示。
- **必须安装 `oidc-login` 插件。** 未运行 `kubectl krew install oidc-login` 时，exec 配置块会在客户端报错。该插件是文档明确要求的前置条件。
- **配置 Keycloak 用户时设置 `emailVerified: true`。** 第一阶段尚未在渲染的 `AuthenticationConfiguration` 中添加 `claimValidationRules` 条目，因此 Chart 不会强制校验 `email_verified`。请在 `KeycloakRealmUser` 上设置 `emailVerified: true`（或通过 Keycloak UI 完成邮箱验证流程），以确保持有指定 `users[].email` 的身份真实可信。`cozy` realm 默认开启 `duplicateEmails: false`，可防止第二个账号冒用已注册的邮箱地址。如果签发方在令牌中显式返回 `email_verified: false`，apiserver 会将其拒绝（k8s 上游行为）；缺少该声明时则视为已验证。通过 CEL `claimValidationRules` 将其设为硬性门禁是后续的安全加固方向。
- **使用自签名 CA 的自定义签发方。** 在 `CustomConfig` 模式下，你可以直接在 `issuer.certificateAuthority` 下内联提供 CA 证书，而旧版 `--oidc-*` 标志方式无法做到这一点。

## 本特性的非目标范围

- **按租户划分的 Keycloak realm。** 托管多租户身份（由租户自主管理的托管用户目录）是另一项独立提案，基于 Keycloak Organizations 进行评估。可在[社区提案](https://github.com/cozystack/community/pull/24)中跟进进展。
- **将外部 IdP 联合到平台 `cozy` realm。** 为 Cozystack 平台本身提供自带 IdP 是另一个独立问题——本特性针对的是为托管服务自带 IdP。
- **同一租户内的跨集群单点登录（SSO）。** 这是设计使然：每个集群都有独立的受众，正是按集群隔离的核心原语。
- **RFC 8693 令牌交换。** 属于未来可能的优化方向，按集群客户端与受众模型并不需要它。
