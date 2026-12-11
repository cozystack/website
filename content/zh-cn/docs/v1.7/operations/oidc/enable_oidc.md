---
title: 启用 OIDC 服务器
linkTitle: OIDC 服务器
description: 如何启用 OIDC 服务器
weight: 36
aliases:
- /docs/v1.7/oidc/enable_oidc
source_digest: sha256:b1c4a38a8c39aef4b8846dc0f3e2ac52e558077765c8729505303b636983161c
l10n: mt
translation_review: auto-reviewed
---

## 前置条件

1. **OIDC 配置**
   API Server 必须已配置启用 OIDC。如果使用 Talos Linux，你的机器配置应包含以下参数：

   ```yaml
   cluster:
     apiServer:
       extraArgs:
         oidc-issuer-url: "https://keycloak.example.org/realms/cozy"
         oidc-client-id: "kubernetes"
         oidc-username-claim: "preferred_username"
         oidc-groups-claim: "groups"
   ```

   **使用 Talm 时**
   在 Talm 仓库的 `values.yaml` 中添加：
   ```yaml
   oidcIssuerUrl: "https://keycloak.<YOUR_ROOT_DOMAIN>/realms/cozy"
   ```

2. **域名可达性**
   确保集群内部可访问域名 `keycloak.example.org`，且该域名解析到根 Ingress 控制器。

3. **存储配置**
   存储必须已正确配置。

## 配置步骤

满足所有前置条件后，即可按以下步骤进行配置。

### 步骤 1：在 Cozystack 中启用 OIDC

修补 Platform Package 以启用 OIDC。此操作同时会自动暴露 Keycloak 服务：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge -p '{
  "spec": {
    "components": {
      "platform": {
        "values": {
          "authentication": {
            "oidc": {
              "enabled": true
            }
          }
        }
      }
    }
  }
}'
```

如果需要为 Dashboard 客户端添加额外的重定向 URL（例如通过端口转发访问 Dashboard 时），
请修补 Platform Package。多个重定向 URL 之间使用英文逗号分隔。

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge -p '{
  "spec": {
    "components": {
      "platform": {
        "values": {
          "authentication": {
            "oidc": {
              "keycloakExtraRedirectUri": "http://127.0.0.1:8080/oauth2/callback/*,http://localhost:8080/oauth2/callback/*"
            }
          }
        }
      }
    }
  }
}'
```

{{% alert color="info" %}}
Dashboard 和 LINSTOR 后端的 OIDC 请求默认使用集群内部的 `keycloak-http` Service，而面向浏览器的重定向仍保留外部签发方（issuer）URL。仅当 Keycloak 部署在其他集群内地址时才覆盖 `keycloakInternalUrl`，或将其设为空字符串以恢复外部 OIDC 发现。私有及开发环境证书信任配置请参见[私有 CA 与 Let's Encrypt 测试环境](/docs/v1.7/operations/oidc/self-signed-certificates/)。
{{% /alert %}}

一分钟内，Cozystack 将完成调谐并创建三个新的 `HelmRelease` 资源：

```bash
# kubectl get hr -n cozy-keycloak
cozy-keycloak                    keycloak                    26s    Unknown   Running 'install' action with a timeout of 5m0s
cozy-keycloak                    keycloak-configure          26s    False     dependency 'cozy-keycloak/keycloak-operator' is not ready
cozy-keycloak                    keycloak-operator           26s    False     dependency 'cozy-keycloak/keycloak' is not ready
```

### 步骤 2：等待安装完成

等待所有资源安装成功并进入 `Ready` 状态：

```bash
NAME                 AGE     READY   STATUS
keycloak             2m19s   True    Release reconciliation succeeded
keycloak-configure   2m19s   True    Release reconciliation succeeded
keycloak-operator    2m19s   True    Release reconciliation succeeded
```

<!-- TODO: automate this -->
触发租户调谐：

```
kubectl annotate -n tenant-root hr/tenant-root reconcile.fluxcd.io/forceAt=$(date +"%Y-%m-%dT%H:%M:%SZ") --overwrite
```

### 步骤 3：访问 Keycloak

现在你可以通过 `https://keycloak.example.org` 访问 Keycloak（将 `example.org` 替换为你的基础设施域名）。

运行以下命令获取默认用户 `admin` 的 Keycloak 凭据：

```bash
kubectl get secret -o yaml -n cozy-keycloak keycloak-credentials -o go-template='{{ printf "%s\n" (index .data "password" | base64decode) }}'
```

1. 将域（realm）切换为 `cozy`。
2. 在 `cozy` 域中创建用户。

   参照 [Keycloak 文档](https://www.keycloak.org/docs/latest/server_admin/index.html#proc-creating-user_server_administration_guide)在 `cozy` 域中创建用户。

3. 创建用户后，在 Keycloak 管理控制台中进入该用户的详情页并开启“Verified email”开关。这是 OIDC 认证正常工作所必需的。

4. 将该用户加入 `cozystack-cluster-admin` 组。

5. 现在你应该可以使用 OIDC 凭据登录 Dashboard 了。

   {{% alert color="warning" %}}
   如果 Dashboard 仍提示输入令牌而非用户名/密码，请手动触发其调谐：
   
   ```bash
   kubectl annotate -n cozy-dashboard hr/dashboard reconcile.fluxcd.io/forceAt=$(date +"%Y-%m-%dT%H:%M:%SZ") --overwrite
   ```
   {{% /alert %}}

### 步骤 4：获取 Kubeconfig

要通过 Dashboard 访问集群，请选中已部署的租户并从资源视图中复制对应 Secret，即可下载你的 kubeconfig。

该 kubeconfig 会自动配置为使用 OIDC 认证并默认指向该租户专属的命名空间。

安装 [kubelogin](https://github.com/int128/kubelogin)，这是使用启用了 OIDC 的 kubeconfig 所必需的插件：
```bash
# Homebrew (macOS and Linux)
brew install int128/kubelogin/kubelogin

# Krew (macOS, Linux, Windows and ARM)
kubectl krew install oidc-login

# Chocolatey (Windows)
choco install kubelogin
```
