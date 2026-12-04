---
title: 私有 CA 与 Let's Encrypt 测试环境
linkTitle: 私有 CA 与测试环境
description: 为私有、离线和开发环境配置 OIDC 证书信任
weight: 60
aliases:
- /docs/oidc/self-signed-certificates
- /docs/operations/oidc/self-signed-certificates
source_digest: sha256:b4e50a8c7a3ac2d997340b8e98652ffcc45d9dc480c7886a8f5527d413b93d6b
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何为 Keycloak 配置非公开受信任的证书，并在各个 OIDC 客户端建立信任关系。内容涵盖私有证书颁发机构（CA）、Let's Encrypt 测试环境（staging）、通配符证书、Talos、Kubernetes API Server、浏览器以及 kubelogin。

## 选择证书来源

| 来源 | 推荐用途 | 公开受信任 | 说明 |
| --- | --- | --- | --- |
| Let's Encrypt 生产环境 | 生产环境 | 是 | 受生产速率限制约束。当多个端点共用同一域名时，优先使用 DNS-01 通配符证书。 |
| Let's Encrypt 测试环境 | 临时与开发集群 | 否 | 使用独立账号，速率限制远高于生产环境。仅应在隔离的开发环境客户端中信任测试环境根证书。 |
| 私有 CA | 离线与企业内网环境 | 否 | 将 CA 证书分发至每个信任边界。保持 CA 稳定并在其下轮换叶证书。 |
| 直接自签名叶证书 | 仅限临时诊断 | 否 | 每次更换叶证书都会改变信任锚。请改用自签名签发方引导创建 CA。 |

Let's Encrypt 明确警告不要将其测试环境根证书添加到日常浏览所用的信任库中，因为测试环境证书链未按生产标准接受审计。使用专用浏览器配置文件、一次性虚拟机或隔离的开发工作站，可避免将该信任范围扩大到无关浏览活动中。有关当前测试环境根证书及速率限制，请参见 [Let's Encrypt 测试环境文档](https://letsencrypt.org/docs/staging-environment/)。

{{% alert color="warning" %}}
应信任 CA 证书，而非 Keycloak 当前提供的服务端叶证书。固定信任会定期轮换的叶证书会导致下次证书续期时 OIDC 认证中断。
{{% /alert %}}

## 使用通配符证书减少证书签发次数

Cozystack 可为根域名及其单级子域名共用一张证书。证书必须同时包含根域名（apex）与通配符域名，例如 `example.org` 和 `*.example.org`。

### 由 Cozystack 签发测试环境通配符证书

对于 ingress-nginx 路径，在 Platform 包 values 中启用 DNS-01 与共享通配符签发：

```yaml
publishing:
  certificates:
    issuerName: letsencrypt-stage
    solver: dns01
    wildcard: true
```

按照 [Gateway API 与 DNS-01](/docs/v1.7/networking/gateway-api/) 中的说明配置所选的 DNS-01 提供商。HTTP-01 无法签发通配符证书。启用 Gateway API 时，每个租户 Gateway 各自管理自己的证书，上述 `wildcard` 配置将被忽略。

在将当前有效的 Let's Encrypt 测试环境根证书安装到下文所述的各个信任边界之前，测试环境证书始终处于不受信任状态。测试环境与生产环境的 ACME 账号及速率限制相互独立。

### 提供已有的通配符证书

对于企业 CA 或外部签发的证书，请在发布命名空间（默认为 `tenant-root`）中创建一个 `kubernetes.io/tls` Secret：

```bash
kubectl create secret tls cozystack-wildcard-tls \
  --namespace=tenant-root \
  --cert=wildcard-fullchain.pem \
  --key=wildcard.key
```

然后在 Platform 包 values 中设置该 Secret 名称：

```yaml
publishing:
  certificates:
    wildcardSecretName: cozystack-wildcard-tls
```

根 Ingress 控制器会将该 Secret 用作默认 TLS 证书。系统级 Ingress 资源（包括 Keycloak）会省略各自独立的域名证书并直接使用该默认证书。Cozystack 也会为继承配置的租户 Ingress 控制器复制该 Secret。需要注意的是，`*.example.org` 这样的通配符不会覆盖 `service.tenant.example.org`；请在证书 SAN 中包含所有必需的租户根域名，或改用按租户独立签发的证书。

{{% alert color="warning" %}}
切勿将企业根私钥上传到集群。请向企业 PKI 申请签发通配符证书，或使用作用范围与有效期均受限于该集群的专用中间 CA。
{{% /alert %}}

### 使用 cert-manager 引导创建开发用 CA

对于没有现有 PKI 的一次性开发环境，可使用内置的 `selfsigned-cluster-issuer` 引导创建一份 CA 证书。切勿将其直接用于签发 Keycloak 叶证书。

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: development-root-ca
  namespace: cozy-cert-manager
spec:
  isCA: true
  commonName: Cozystack development root CA
  subject:
    organizations:
      - Cozystack development
  secretName: development-root-ca
  duration: 87600h
  privateKey:
    algorithm: ECDSA
    size: 256
  issuerRef:
    name: selfsigned-cluster-issuer
    kind: ClusterIssuer
---
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: development-ca
spec:
  ca:
    secretName: development-root-ca
---
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: cozystack-wildcard-tls
  namespace: tenant-root
spec:
  secretName: cozystack-wildcard-tls
  dnsNames:
    - example.org
    - "*.example.org"
  issuerRef:
    name: development-ca
    kind: ClusterIssuer
```

CA Secret 位于 `cozy-cert-manager` 命名空间，因为 cert-manager 从其集群资源命名空间读取 `ClusterIssuer` 凭据。待通配符 Secret 就绪后，按上述步骤设置 `publishing.certificates.wildcardSecretName`。如果开发环境需要在集群重建后继续保留信任关系，请备份该 CA Secret；一旦丢失，就需要重新分发新的信任锚。

## 理解信任边界

同一份 CA 证书包可能需要在多个相互独立的位置安装：

- Talos 信任该 CA 以供宿主机级 HTTPS 客户端使用。
- Kubernetes API Server 在 OIDC 发现和获取 JWKS 时使用该 CA 验证 OIDC 签发方。
- kubelogin 在管理员或租户工作站上连接 OIDC 签发方时使用该 CA。
- 浏览器在打开 Keycloak 登录页面时使用该 CA。

kubeconfig 中 `clusters[].cluster.certificate-authority-data` 内嵌的 CA 仅用于验证 Kubernetes API Server，并不用于验证 Keycloak。Cozystack 生成的租户 kubeconfig 目前包含 API Server CA，但不包含 OIDC 签发方 CA。

## 配置 Talos 与 Kubernetes API Server

创建一个 PEM 证书包，包含私有根 CA、当前有效的 Let's Encrypt 测试环境根证书，或在 CA 轮换期间同时包含新旧两个根证书。切勿将叶证书放入此证书包。

在 Talm 项目的 `values.yaml` 中设置签发方与 CA 路径：

```yaml
oidcIssuerUrl: "https://keycloak.example.org/realms/cozy"

extraApiServerArgs:
  oidc-ca-file: /etc/ssl/certs/ca-certificates.crt
```

创建一个附加补丁文件（side-patch），例如 `oidc-private-ca.yaml`：

```yaml
cluster:
  apiServer:
    extraVolumes:
      - hostPath: /etc/ssl/certs/ca-certificates.crt
        mountPath: /etc/ssl/certs/ca-certificates.crt
        readonly: true
---
apiVersion: v1alpha1
kind: TrustedRootsConfig
name: oidc-ca
certificates: |-
  -----BEGIN CERTIFICATE-----
  <CA_CERTIFICATE>
  -----END CERTIFICATE-----
```

`TrustedRootsConfig` 会将该 CA 追加到 Talos 宿主机证书包中。仍需显式配置 `extraVolumes`，因为 `kube-apiserver` 容器不会自动继承该宿主机文件。在 Talos Schema 中，`readonly` 键为全小写。

如果控制平面节点无法解析外部 Keycloak 主机名，请在同一附加补丁中添加一份 `StaticHostConfig` 文档：

```yaml
---
apiVersion: v1alpha1
kind: StaticHostConfig
name: 192.0.2.10
hostnames:
  - keycloak.example.org
```

`name` 为目标 IP 地址，`hostnames` 为顶层列表。`StaticHostConfig` 取代了已弃用的 `machine.network.extraHostEntries` 配置。如果正常 DNS 已经可以正确解析签发方域名，则可省略此段。

预览并将合成后的配置应用到每个控制平面节点。非空的 Talm 附加补丁需要锚定到单个节点：

```bash
talm apply --dry-run -f nodes/controlplane-1.yaml -f oidc-private-ca.yaml
talm apply -f nodes/controlplane-1.yaml -f oidc-private-ca.yaml
```

对每个控制平面节点重复上述操作。在修改 OIDC 配置期间，请始终保留一份可用的管理员 kubeconfig。

{{% alert color="info" %}}
托管在同一集群中的 OIDC 签发方不会导致 `kube-apiserver` 启动死循环。Kubernetes 会异步初始化 OIDC 发现，并在 Keycloak 不可用期间持续重试。API Server 可以正常启动，只是 OIDC 令牌认证在发现成功前会暂时失败。
{{% /alert %}}

## 配置 Cozystack OIDC 客户端

按照[启用 OIDC 服务器](/docs/v1.7/operations/oidc/enable_oidc/)启用 OIDC。保持默认的内部 Keycloak URL 并开启 TLS 验证：

```yaml
authentication:
  oidc:
    enabled: true
    insecureSkipVerify: false
    keycloakInternalUrl: "http://keycloak-http.cozy-keycloak.svc:8080/realms/cozy"
```

Dashboard 和 LINSTOR 的 oauth2-proxy 实例仍保留外部签发方和浏览器登录 URL，但会将令牌、JWKS、userinfo 和登出请求发往内部 HTTP Service。因此它们不需要信任私有 Ingress CA。`authentication.oidc.insecureSkipVerify` 仅控制这些 oauth2-proxy 实例，并不影响 `kube-apiserver`、kubelogin 或浏览器的信任配置。

### Keycloak 信任库（truststore）

Keycloak 无需信任签发其自身 Ingress 证书的 CA。TLS 在 Ingress 控制器处终止，Keycloak Pod 通过 `keycloak-http` Service 接收 HTTP 流量。

仅当 Keycloak 主动向私有端点（例如外部身份提供商、LDAPS 服务器或 SMTP 服务器）发起 TLS 连接时，才需要在其信任库中配置私有 CA。上游 Keycloak 通过 `KC_TRUSTSTORE_PATHS` 支持加载 PEM 或 PKCS12 文件，但当前 Cozystack Keycloak Chart 尚未暴露用于挂载此类文件的额外卷挂载配置。仅靠 `extraEnv` 是不够的，因为还必须挂载该 CA 文件。在配置此类场景前，应先为 Chart 添加原生支持；切勿手动修补生成的 StatefulSet，因为 Flux 会将其调谐还原。

## 配置浏览器与 kubelogin

将私有根 CA 或当前有效的 Let's Encrypt 测试环境根证书安装到专用浏览器配置文件或隔离的工作站信任库中。验证证书 SAN 包含精确的外部 Keycloak 主机名。

在每个 kubelogin 客户端上保存该 CA 证书包并测试签发方发现：

```bash
kubectl oidc-login setup \
  --oidc-issuer-url=https://keycloak.example.org/realms/cozy \
  --oidc-client-id=kubernetes \
  --certificate-authority=/path/to/oidc-ca.pem
```

在生成的 kubeconfig 的 kubelogin exec 参数中添加相同选项：

```yaml
users:
  - name: oidc
    user:
      exec:
        apiVersion: client.authentication.k8s.io/v1
        command: kubectl
        args:
          - oidc-login
          - get-token
          - --oidc-issuer-url=https://keycloak.example.org/realms/cozy
          - --oidc-client-id=kubernetes
          - --certificate-authority=/path/to/oidc-ca.pem
```

kubelogin 还支持通过 `--certificate-authority-data` 嵌入经 base64 编码的公开 CA 证书包。如果该 CA 已安装在工作站系统信任库中，则可省略这两个选项。

{{% alert color="warning" %}}
全局 kubectl 的 `--certificate-authority` 选项用于验证 Kubernetes API Server，而 `kubectl oidc-login ... --certificate-authority` 用于验证 Keycloak。设置其中一个并不会对另一个生效。
{{% /alert %}}

## 验证完整链路

对照目标 CA 证书包验证服务端出示的主机名与证书链：

```bash
openssl s_client \
  -connect keycloak.example.org:443 \
  -servername keycloak.example.org \
  -CAfile /path/to/oidc-ca.pem \
  -verify_return_error </dev/null
```

通过同一信任路径拉取发现文档：

```bash
curl --fail --cacert /path/to/oidc-ca.pem \
  https://keycloak.example.org/realms/cozy/.well-known/openid-configuration
```

检查 `kube-apiserver` 是否已同时接收到 OIDC 参数与 CA 挂载：

```bash
kubectl get pod -n kube-system -l component=kube-apiserver \
  -o jsonpath='{range .items[0].spec.containers[0].command[*]}{.}{"\n"}{end}' | grep oidc

kubectl get pod -n kube-system -l component=kube-apiserver \
  -o jsonpath='{range .items[0].spec.containers[0].volumeMounts[*]}{.name}{"\t"}{.mountPath}{"\n"}{end}' | grep ca-certificates
```

最后，运行 kubelogin setup 并使用 OIDC kubeconfig 访问集群。如果 `kube-apiserver` 启动时 Keycloak 尚不可用，请在 Keycloak 恢复可达后等待约一个重试周期再重新测试。

## 轮换私有 CA

请采用重叠过渡期，确保任何客户端都不会遇到尚未信任其签发方的叶证书：

1. 在 Talos、`kube-apiserver`、kubelogin 客户端、浏览器以及其他所有消费方中，将新根证书与旧根证书并列添加。
2. 确保 `kube-apiserver` 及常驻客户端重新加载扩展后的证书包（`kube-apiserver` 在启动时读取其 OIDC CA 配置）。
3. 由新 CA 签发并部署新的 Keycloak 或通配符叶证书。
4. 从各类客户端验证 OIDC 登录，并等待所有必需端点均不再提供仅含旧根的证书链。
5. 移除旧根证书，并再次重新加载各消费方配置。

在分发新根证书之前启用新根签发的叶证书会导致认证中断；而在所有旧根叶证书替换完成之前移除旧根证书则会引发相反方向的中断。

## 故障排查

- **kubelogin 报错 `x509: certificate signed by unknown authority`**：在工作站上安装签发方 CA，或在 kubelogin 的 exec 参数中添加 `--certificate-authority`。
- **`kube-apiserver` 报告未知颁发机构**：检查每个控制平面节点上的 `oidc-ca-file`、`extraVolumes` 挂载及 CA 证书包。
- **浏览器对 Let's Encrypt 测试环境发出警告**：在隔离的浏览器配置文件中安装当前测试环境根证书之前，这属于预期行为。
- **证书有效但主机名不匹配**：使用包含外部 Keycloak 主机名的 SAN 重新签发证书。`StaticHostConfig` 只影响域名解析，不会改变证书身份。
- **OIDC 返回 `authenticator not initialized`**：检查 DNS 或 `StaticHostConfig`、网络连通性、CA 证书链及签发方发现 URL。Kubernetes 会自动重试初始化。
- **修改 `authentication.oidc.insecureSkipVerify` 对 kubectl 登录无效**：该参数仅作用于 Dashboard 和 LINSTOR 的 oauth2-proxy，不影响 `kube-apiserver` 或 kubelogin。
- **通配符对根服务生效，但对嵌套租户主机名无效**：单级通配符不会跨 DNS 标签层级匹配。请为租户根域名添加 SAN，或签发单独的通配符证书。
