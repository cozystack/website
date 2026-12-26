---
title: 如何将 Google 配置为身份提供商
linkTitle: Google
description: 如何将 Google 配置为身份提供商
weight: 30
aliases:
- /docs/v1.7/oidc/identity_providers/google
source_digest: sha256:88298d94da673c27e3d738e4627403017b36de1a9e5eb6bd555cfbfab3e98ae7
l10n: mt
translation_review: auto-reviewed
---

## 配置 Google

- 前往 [Google Console](https://console.cloud.google.com/apis/dashboard)，使用 Google 账号登录后即可看到 Google 开发者控制台。登录后，点击左上角下拉菜单以创建新项目。
![1](/img/OIDC/identity_providers/google/1.jpeg)

- 点击“New Project”继续。
![2](/img/OIDC/identity_providers/google/2.jpeg)

- 输入自定义项目名称；如果拥有多个组织，请选择对应的组织。完成后点击“Create”。
![3](/img/OIDC/identity_providers/google/3.jpeg)

- 项目创建完成后会出现提示配置同意屏幕（consent screen）的弹窗。如果未出现，请前往控制台进入“Explore and enable APIs”选项，然后依次点击“Credentials” > “Configure Consent Screen”进入下一步。
![4](/img/OIDC/identity_providers/google/4.jpeg)

- 选择“External”（以允许任意 Google 账号登录我们的应用），然后点击“Create”。
![5](/img/OIDC/identity_providers/google/5.jpeg)

- 随后页面会跳转到应用配置页，需要填写以下信息：
    - Application type：Public
    - Application name：你的应用名称
    - Authorised domains：你的应用顶级域名
    - Application Homepage link：你的应用主页链接
    - Application Privacy Policy link：你的应用隐私政策链接

- 接下来，前往导航栏中的“Create Credentials”选项，并点击“OAuth Client ID”。
![6](/img/OIDC/identity_providers/google/6.jpeg)

- 将 Application type 选择为“Web application”，并自定义应用名称。然后在“Authorized Redirect URIs”下填入 Keycloak 选项卡中提供的回调链接，点击“Create”。该链接格式类似如下：
```bash
https://YOUR_KEYCLOAK_DOMAIN/auth/realms/cozy/broker/google/endpoint
```
![7](/img/OIDC/identity_providers/google/7.jpeg)

- 创建完成后会弹出包含下一步所需信息的窗口。下一步需要用到“Client ID”和“Client secret”，请妥善保存。
![8](/img/OIDC/identity_providers/google/8.jpeg)

## 配置 Keycloak 身份提供商
按以下配置创建一个 `KeycloakRealmIdentityProvider` 资源：

```yaml
apiVersion: v1.edp.epam.com/v1
kind: KeycloakRealmIdentityProvider
metadata:
  name: google
spec:
  realmRef:
    name: keycloakrealm-cozy
    kind: ClusterKeycloakRealm
  alias: google
  authenticateByDefault: false
  enabled: true
  providerId: "google"
  config:
    clientId: "YOUR GOOGLE APP ID"
    clientSecret: "YOUR GOOGLE APP SECRET"
    syncMode: "IMPORT"
  mappers:
    - name: "username"
      identityProviderMapper: "oidc-username-idp-mapper"
      identityProviderAlias: "google"
      config:
        target: "LOCAL"
        syncMode: "INHERIT"
        template: "${ALIAS}---${CLAIM.email}"
```
