---
title: Grafana OIDC 身份认证
linkTitle: OIDC 身份认证
description: 为租户用户提供基于个人身份的 Grafana 访问能力，实现按实例受众（audience）隔离与租户成员资格校验。
weight: 5
source_digest: sha256:382ae3140e8b19ab3c5e472ea564746a848e3e316cb66b103ab679347f56ba73
l10n: mt
translation_review: auto-reviewed
---

Cozystack 的 Grafana 实例可以通过 OIDC 对用户进行身份认证，而不再依赖共享的 `admin_user` / `admin_password` Secret。启用后，每位用户都拥有独立身份、按用户记录的审计日志，以及可通过从 `Monitoring` CR 的 `spec.oidc.users` 中移除该用户来撤销的角色权限（前提是列表中至少保留一个其他条目，参见[分配角色](#分配角色)）。

身份模型有意设计为**按实例隔离**而非按租户隔离：每个 Monitoring 实例（每个命名空间内一个内部的 `monitoring-system` release——包括各租户自身以及 `tenant-root` 中的平台实例）都拥有独立的 OIDC 受众（audience），为实例 A 签发的令牌会被实例 B 的 Grafana 拒绝。跨租户登录还会额外受到 `allowed_groups` 门禁阻断，该门禁限定了 release 所在命名空间范围的 `<ns>-{view,use,admin,super-admin}` 用户组（由租户 Chart 托管，并通过 `cozy` realm 中平台托管的 `groups` scope 注入每个令牌）。完整设计依据参见[设计提案](https://github.com/cozystack/community/pull/24)。租户 kube-apiserver 的 Phase 1（[cozystack/cozystack#3044](https://github.com/cozystack/cozystack/pull/3044)）采用相同模型；本 Grafana 集成正是该 PR 正文中提到的 Phase 1 后续实现。

{{% alert color="info" %}}
无论是否启用 OIDC，release 命名空间中的 `grafana-admin-password` Secret 都会保留作为应急（break-glass）登录路径。选择器不会修改 `disable_login_form`。
{{% /alert %}}

## 模式

通过 `Monitoring` CR 上的 `spec.oidc.mode` 选择身份源：

- **`None`** ——默认值。不启用 OIDC，仅 `admin_user` / `admin_password` Secret 有效。现有实例的渲染结果与之前完全一致。
- **`System`** ——通过按实例的机密客户端（confidential client）和受众绑定，信任平台 `cozy` Keycloak realm。用户为 Cozystack 平台管理员已在 `cozy` 中预置的账号，租户无需自行维护用户目录。
- **`CustomConfig`** ——直接信任租户提供的身份签发方（BYO IdP：Okta、Auth0 或客户自建 Keycloak），不经过 `cozy`。

## 启用 OIDC——`System` 模式

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Monitoring
metadata:
  name: monitoring
  namespace: tenant-acme
spec:
  oidc:
    mode: System
    users:
      - email: alice@acme.example
        role: Admin
      - email: bob@acme.example
        role: Editor
      - email: carol@acme.example
        role: Viewer
  # ...
```

Cozystack 会自动创建以下资源。下文中所有派生标识符均使用 `<release>`，即实际承载 OIDC 模板的内部 HelmRelease 名称。`Monitoring` CR 的 release 名称强制固定为 `monitoring`（`check-release-name.yaml` 会拒绝任何其他名称），其内部 release 恒为 `<release-name>-system`，因此每个命名空间中的 `<release>` 字面值均为 `monitoring-system`——对应上述 CR 即 `tenant-acme-monitoring-system`。各实例通过命名空间而非 release 名称区分：

- 在 `cozy` realm 中创建一个按实例的 **`KeycloakClient`**，其 `clientId` 设为 `<namespace>-<release>`（对于上述 CR 为 `tenant-acme-monitoring-system`）。采用机密客户端模式（`clientAuthenticatorType: client-secret`），`secret` 取自 Chart 托管的 Kubernetes Secret，`redirectUris` 锁定为 `https://grafana.<host>/login/generic_oauth`。
- 一个按实例的 **`KeycloakClientScope`**，其 audience mapper 将令牌的 `aud` 声明固定为上述 `clientId`——这正是隔离原语。
- 一个持久化的 Kubernetes **Secret**，保存机密 `client-secret`（首次安装时随机生成，升级时保持不变）。
- 一个由 Chart 托管的 **users-reconcile Job**（`<release>-oidc-users`），在每次调谐时将 `spec.oidc.users[]` 同步到 Grafana 实例中：创建缺失的 Grafana 账号、更新角色并清理过期的组织成员。当 `users[]` 非空时作为 post-install / post-upgrade 钩子运行；为空时省略（便于 BYO IdP 场景）。
- 在 Grafana CR 的 **`spec.config`** 下生成一个 **`auth.generic_oauth`** 条目（单个字面键名为 `auth.generic_oauth` 的 ini 段键，访问路径为 `spec.config["auth.generic_oauth"]`，而非两层嵌套的 `auth` / `generic_oauth`），连接到平台 realm 签发方（默认为 `cozy`，通过 `authentication.oidc.realmName` 设置）、按实例 audience scope 以及租户成员门禁：

  ```ini
  allowed_groups        = <namespace>-view <namespace>-use <namespace>-admin <namespace>-super-admin
  groups_attribute_path = groups
  ```

  在 Grafana v11.x+ 上，`groups_attribute_path` 必须与 `allowed_groups` 配合使用：如果缺少该项，无论 userinfo 端点返回什么内容，Grafana 提取出的 `user.Groups` 切片都将为空，从而以“user not a member of one of the required groups”拒绝每一次登录，即便令牌携带了正确的声明。JMESPath 表达式 `groups` 用于读取 userinfo 中的顶层 `groups` 数组，这正是 Keycloak 的 `oidc-group-membership-mapper` 输出的格式。

  当 `spec.oidc.users[]` 非空时，Chart 还会强制写入以下配置：

  ```ini
  skip_org_role_sync                = true
  oauth_allow_insecure_email_lookup = true
  allow_sign_up                     = false
  ```

  `skip_org_role_sync=true` 防止登录过程覆盖 users-Job 分配的角色；`oauth_allow_insecure_email_lookup=true` 允许 Grafana 按邮箱将 OIDC 身份关联到预创建的本地账号；`allow_sign_up=false` 则是隔离关键——若未设置，Grafana 默认的 `allow_sign_up=true` 与 `skip_org_role_sync=true` 结合后，会为每个进入登录流程的 `cozy` realm 身份自动创建一个 Viewer 账号。

### 前置条件

`System` 模式要求开启平台级 OIDC 功能（Cozystack 平台配置值中的 `authentication.oidc.enabled`）。若该开关关闭，Chart 会在渲染时直接报错并给出清晰提示。请联系 Cozystack 平台管理员启用该功能，或改用 `CustomConfig`。

## 启用 OIDC——`CustomConfig` 模式

接入自有身份签发方。支持两种**互斥**的配置传入方式：

```yaml
spec:
  oidc:
    mode: CustomConfig
    customConfig:
      config:
        enabled: "true"
        client_id: my-grafana
        client_secret: xxxxxxxx
        auth_url: https://idp.acme.example/protocol/openid-connect/auth
        token_url: https://idp.acme.example/protocol/openid-connect/token
        api_url: https://idp.acme.example/protocol/openid-connect/userinfo
        scopes: openid email profile groups
    users:
      - email: alice@acme.example
        role: Admin
```

或者通过租户命名空间中已有的 Secret 传入，其中 `auth.ini` 键包含现成的 `[auth.generic_oauth]` ini 片段：

```yaml
spec:
  oidc:
    mode: CustomConfig
    customConfig:
      secretRef:
        name: acme-byo-grafana-auth
```

同时设置 `config` 和 `secretRef.name`（或两者均不设置）均会导致渲染失败。在 `CustomConfig` 模式下，不会在 `cozy` 中创建任何 Keycloak 对象，Grafana 实例直接信任运维人员提供的签发方。

`secretRef` 路径具有完全权威性——Chart 不会向运维人员提供的 ini 片段叠加任何键。使用 `secretRef` 时，`spec.oidc.users[]` **必须**为空（否则 Chart 渲染失败），因为 users-Job 无法推导它看不到的配置内容。

在 `inline config` 路径下，当 `users[]` 非空时，Chart 强制的 users 映射契约（`skip_org_role_sync=true`、`oauth_allow_insecure_email_lookup=true`、`allow_sign_up=false`）会合并覆盖在你的配置映射*之上*并在所有冲突中胜出：Chart 执行 `merge $chartForced $yourConfig`，而 Helm 的 `merge` 会保留左侧（Chart）的值，仅从右侧补充缺失的键——因此你无法覆盖这三个选项。与 `System` 模式不同，`CustomConfig` 不会自动替你开启 `enabled`：你的 `config` **必须**包含 `enabled: "true"`，否则 Grafana 会保持 `auth.generic_oauth` 禁用且不显示登录按钮。如果你的 BYO IdP 输出的 `groups` 结构与 Grafana 预期不同，请在 inline 映射中添加 `groups_attribute_path` 以指向正确的 JMESPath。

## 分配角色

角色由 **`spec.oidc.users[]`** 驱动，而非由用户组归属决定：每个条目包含一个 `email`（登录时与 OIDC `email` 声明匹配）和一个 `role`（Grafana 组织级角色：`Admin`、`Editor` 或 `Viewer`）。users-Job 在每次调谐时创建或更新本地 Grafana 账号并清理过期成员。将用户从列表中移除会在下一次应用 Chart 时撤销其访问权限——users-Job 会将其移出 Grafana 组织（`DELETE /api/orgs/1/users/<id>`），这是变更组织成员关系而非删除底层 Grafana 账号；重新添加该用户则会再次为其配置权限。此行为仅在列表中至少保留一个条目时有效。由于 users-Job 仅在 `users[]` 非空时才会被渲染，移除最后一个条目会跳过清理阶段：该账号仍保留其组织角色，必须手动将其从 Grafana 组织中移除。同时，Chart 也会停止强制设置 `allow_sign_up=false` 和 `skip_org_role_sync=true`，从而恢复 Grafana 的默认注册行为，使租户组成员在首次登录时即可创建 Viewer 账号。

登录授权是独立校验的：令牌持有者**必须**属于该 release 对应的某个租户级 `cozy` realm 用户组（`<namespace>-view`、`<namespace>-use`、`<namespace>-admin`、`<namespace>-super-admin`），`allowed_groups` 才会放行登录。在 `System` 模式下，该门禁无条件生效，与 `users[]` 无关。

通过 Keycloak UI 或使用 `KeycloakRealmUser` CR 将用户加入 `cozy` 中对应的租户用户组：

```yaml
apiVersion: v1.edp.epam.com/v1
kind: KeycloakRealmUser
metadata:
  name: alice-acme
  namespace: cozy-keycloak
spec:
  realmRef:
    name: keycloakrealm-cozy
    kind: ClusterKeycloakRealm
  username: alice@acme.example
  email: alice@acme.example
  emailVerified: true
  passwordSecret:
    name: alice-acme-password
    key: password
  groups:
    - tenant-acme-admin
```

`cozy` realm 是名为 `keycloakrealm-cozy` 的集群级 `ClusterKeycloakRealm`，因此必须使用 `spec.realmRef`（而非 `spec.realm`）并指定 `kind: ClusterKeycloakRealm`。`spec.passwordSecret` 指向同一命名空间内保存初始密码的 Secret（`kubectl create secret generic alice-acme-password --namespace cozy-keycloak --from-literal=password=...`）；该 CRD 虽然也接受内联 `spec.password`，但已弃用，推荐使用 `passwordSecret`。

## 登录

打开 `https://grafana.<host>`，点击登录表单下方的“Sign in with Keycloak”。Grafana 会向 `cozy` 发起 OAuth 授权码流程，获取 `aud` 与该 Monitoring 实例 `clientId` 匹配的令牌，根据 `allowed_groups` 校验 `groups` 声明，随后按邮箱查找预创建的 Grafana 账号并授予由 users-Job 分配的角色。

登录表单上的 `admin_user` / `admin_password` 字段仍连接到 `grafana-admin-password` 并保持可用。

## 前置条件与注意事项

- **Keycloak 用户需设置 `emailVerified: true`。** Grafana 本身不强制校验 `email_verified`：其 `auth.generic_oauth` 提供方没有声明校验选项（声明处理仅支持 JMESPath，且由于角色由 users-Job 驱动，此处未使用 `role_attribute_path`）。因此请在 Keycloak 侧强制执行：在 `KeycloakRealmUser` 上设置 `emailVerified: true`（或在 Keycloak UI 中添加 `VERIFY_EMAIL` 必需操作 / 完成邮箱验证流程），以确保持有某邮箱的身份真实可靠。此外，`cozy` realm 默认启用的 `duplicateEmails: false` 也能防止第二个账号冒领已注册的邮箱地址。
- **在 Grafana v11.x+ 上，`groups_attribute_path` 并非可选项。** Chart 在 `System` 模式下会自动配置该项；而在 `CustomConfig` 内联模式下，如果 IdP 输出顶层 `groups` 数组，运维人员必须显式添加 `groups_attribute_path: groups`。否则 `allowed_groups` 会静默失效并导致每次登录均失败。
- **使用自签名 CA 的 BYO 签发方。** 在 `CustomConfig` 模式下，`secretRef` 路径是随 `[auth.generic_oauth]` 配置块一并提供 CA 证书包的方式——将 `auth.ini` 和任意 `ca-cert` 文件打包进同一个 Secret，两者都会挂载到 `/etc/grafana/oidc` 下。仅放置文件还不够：必须在 `auth.ini` 中将 `tls_client_ca` 指向该证书文件，Grafana 才会实际信任签发方证书。
- **`admin_user` 始终保留为应急通道。** 即使在 `mode: System` 下，登录表单和 `grafana-admin-password` Secret 仍然有效。锁定表单属于后续安全加固工作。
- **模式切换是非破坏性的。** 仅当 `spec.oidc.mode` 不为 `None` *且* `spec.oidc.users[]` 非空时，才会渲染 users-Job。因此将 `spec.oidc.mode` 从 `System` 切回 `None` 不会运行调谐或清理流程：由 Job 创建的 Grafana 账号会原样保留，只是登录表单不再提供 OIDC 登录入口。切回 `System` 后会恢复针对这些既有账号的 `spec.oidc.users[]` 调谐。

## 本特性不包含的范围

- **按租户划分 Keycloak realm。** 托管多租户身份属于独立提案，正在围绕 Keycloak Organizations 进行评估，可在[社区提案](https://github.com/cozystack/community/pull/24)中跟踪进展。
- **将外部 IdP 联邦接入平台 `cozy` realm。** 为 Cozystack 平台本身接入 BYO 属于另一个问题——本特性面向的是为托管服务接入 BYO。
- **通过 Keycloak 端会话注销端点实现完整登出。** 原生 `auth.generic_oauth` 仅涵盖 OAuth 部分；`backend-logout-url` 的对接属于后续工作。
- **服务器级 `GrafanaAdmin` 提权。** 所有 Grafana 实例（平台和租户）最高仅授予组织级 `Admin`；未接入 `allow_assign_grafana_admin`，且 `Monitoring` CR 未暴露开启该能力的字段。
- **超出 Admin/Editor/Viewer 的角色粒度。** 权限分配面仅限 Grafana 组织角色；团队成员资格或仪表板级权限需在带外管理。
