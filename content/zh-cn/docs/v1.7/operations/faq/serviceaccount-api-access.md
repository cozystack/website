---
title: 使用 ServiceAccount 令牌访问 API
linkTitle: ServiceAccount API 访问
description: 如何在 Cozystack 中获取并使用 ServiceAccount 令牌。
weight: 20
aliases:
- /docs/v1.7/operations/api-access
source_digest: sha256:549b2dfc9aaf4ca8af493e6415e49445c3390e7ec9e11d4cea82854f3ab62071
l10n: mt
translation_review: auto-reviewed
---

## 前置条件

在开始之前，请确认：
-   Cozystack 中已存在目标租户。
    如果尚未创建，请参见[创建用户 Tenant](/docs/v1.7/getting-started/create-tenant/)。
-   你拥有目标租户命名空间的访问权限（通过 OIDC 凭据或管理员 kubeconfig）。
-   已安装并配置好 `kubectl`。
-   （可选）已安装 `jq`。

## 获取 ServiceAccount 令牌

Cozystack 中的每个租户都有一个包含 ServiceAccount 令牌的 Secret。
该 Secret 与租户同名，并位于该租户的命名空间内。

{{< tabs name="get_token" >}}
{{% tab name="Dashboard" %}}

1.  以具有该租户访问权限的用户身份登录 Dashboard。
1.  如有需要，将上下文切换至目标租户。
1.  在左侧导航栏中，进入 **Administration** → **Info** 页面，并打开 **Secrets** 选项卡。
1.  找到名为 `tenant-<name>`（例如 `tenant-team1`）且 **Key** 为 **token** 的 Secret。
1.  点击眼睛图标显示 **Value** 字段，然后点击显示出来的数据。文本将自动复制到剪贴板。

{{% /tab %}}

{{% tab name="kubectl" %}}

获取名为 `<name>` 的租户的令牌：

```bash
kubectl -n tenant-<name> get tenantsecret tenant-<name> -o json | jq -r '.data.token | @base64d'
```

将令牌保存到环境变量中，供后续命令使用：

```bash
export TOKEN=$(kubectl -n tenant-<name> get tenantsecret tenant-<name> -o json | jq -r '.data.token | @base64d')
```

{{% /tab %}}
{{< /tabs >}}

## 使用令牌访问 API

获取到令牌后，你可以[生成 kubeconfig](/docs/v1.7/operations/faq/generate-kubeconfig/) 供 kubectl 使用，也可以如下直接使用 `curl` 调用 API。

{{% alert color="warning" %}}
**令牌安全**

Cozystack 中的 ServiceAccount 令牌默认**永不过期**。请像保管密码一样妥善保管这些令牌。
{{% /alert %}}

### 测试连接

首先，验证你的 kubectl 上下文指向了正确的 Cozystack 集群：

```bash
kubectl config current-context
kubectl cluster-info
```

接下来，获取 API Server 地址：

```bash
export API_SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
```

然后，从租户 Secret 中提取 CA 证书：

```bash
kubectl -n tenant-<name> get secret tenant-<name> -o jsonpath='{.data.ca\.crt}' | base64 -d > ca.crt
```

现在，测试连接：

```bash
curl --cacert ca.crt -H "Authorization: Bearer ${TOKEN}" ${API_SERVER}/api
```

> 测试完成后可以删除 `ca.crt`。
