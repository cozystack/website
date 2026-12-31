---
title: 如何将 GitLab 配置为身份提供商
linkTitle: GitLab
description: 如何将 GitLab 配置为身份提供商
weight: 30
aliases:
- /docs/v1.7/oidc/identity_providers/gitlab
source_digest: sha256:edb8b408ed52d481e2c348686acc54aac97ddbe4c4e154f1aa9bd268ed820533
l10n: mt
translation_review: auto-reviewed
---

你可以将 GitLab 配置为 Keycloak 的身份提供商。

### 概述

## 在 GitLab 中创建应用

- 打开 `https://gitlab.com/groups/<YOUR_GROUP>/-/settings/applications`
- 点击 `Add new application`
- Name 填写 `cozy`，Redirect URI 填写 `https://keycloak.<root-host>/realms/cozy/broker/gitlab/endpoint`
- 勾选 Confidential、`api`、`read_api`、`read_user`、`openid`、`profile`、`email`
- 复制并保存生成的 Secret


## 配置 Keycloak 身份提供商
按以下配置创建一个 `KeycloakRealmIdentityProvider` 资源：

```yaml
apiVersion: v1.edp.epam.com/v1
kind: KeycloakRealmIdentityProvider
metadata:
  name: gitlab
spec:
  realmRef:
    name: keycloakrealm-cozy
    kind: ClusterKeycloakRealm
  alias: gitlab
  authenticateByDefault: false
  enabled: true
  providerId: "gitlab"
  config:
    clientId: "YOUR GITLAB APP ID"
    clientSecret: "YOUR GITLAB APP SECRET"
    syncMode: "IMPORT"
  mappers:
    - name: "username"
      identityProviderMapper: "oidc-username-idp-mapper"
      identityProviderAlias: "gitlab"
      config:
        target: "LOCAL"
        syncMode: "INHERIT"
        template: "${ALIAS}---${CLAIM.preferred_username}"
```
