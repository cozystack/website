---
title: 白标定制
linkTitle: 白标定制
description: 自定义 Cozystack 控制台和 Keycloak 认证页面中的品牌元素，包括自定义 Keycloak 主题
weight: 50
source_digest: sha256:f4c74895ebd1f0507302ddeabf375b278e9008db7a2813440194082dd2cab970
l10n: mt
translation_review: auto-reviewed
---

白标定制允许你在控制台界面和 Keycloak 认证页面中，用自有徽标与文本替换默认的 Cozystack 品牌标识。

## 概述

品牌定制通过平台 Package 中的 `branding` 字段（`spec.components.platform.values.branding`）进行配置，并自动同步至：

- **控制台**：徽标、页面标题、页脚文本、网站图标（favicon）以及租户标识
- **Keycloak**：认证页面上的领域显示名称

## 配置

编辑平台 Package，添加或更新 `branding` 配置块：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full # use your variant
  components:
    platform:
      values:
        branding:
          # Dashboard branding
          titleText: "My Company Dashboard"
          footerText: "My Company Platform"
          tenantText: "Production v1.0"
          logoText: ""
          logoSvg: "<base64-encoded SVG>"
          iconSvg: "<base64-encoded SVG>"
          # Keycloak branding
          brandName: "My Company"
          brandHtmlName: "<div style='font-weight:bold;'>My Company</div>"
```

应用变更：

```bash
kubectl apply --server-side --filename platform-package.yaml
```

## 配置字段

### 控制台字段

| 字段 | 默认值 | 说明 |
| --- | --- | --- |
| `titleText` | `Cozystack Dashboard` | 浏览器标签页标题和控制台页眉文本。 |
| `footerText` | `Cozystack` | 控制台页脚显示的文本。 |
| `tenantText` | 平台版本字符串 | 控制台中显示的版本或租户标识。 |
| `logoText` | `""`（空） | 纯文本替代徽标。未提供 SVG 徽标时使用。 |
| `logoSvg` | Cozystack 徽标（base64） | 控制台页眉显示的 Base64 编码 SVG 徽标。 |
| `iconSvg` | Cozystack 图标（base64） | 用作浏览器 favicon 的 Base64 编码 SVG 图标。 |

### Keycloak 字段

| 字段 | 默认值 | 说明 |
| --- | --- | --- |
| `brandName` | 未设置 | 显示在 Keycloak 浏览器标签页中的纯文本领域名称。 |
| `brandHtmlName` | 未设置 | 显示在 Keycloak 登录页面上的 HTML 格式领域名称，支持内联 HTML/CSS 样式。 |

## 准备 SVG 徽标

### 主题感知 SVG 变量

控制台支持在 SVG 内容中使用可自适应浅色和深色主题的模板变量：

- `{token.colorText}`——在运行时替换为当前主题的文本颜色

{{< note >}}
`{token.colorText}` 语法**并非合法的 XML**。该属性值刻意不加引号，因为控制台在渲染前会对 SVG 源码执行原始字符串替换——将 `{token.colorText}` 替换为实际颜色值。这意味着包含此类占位符的 SVG 文件无法直接在浏览器中打开，也无法通过 XML 解析器校验。这是预期行为，与上游控制台的实现一致。
{{< /note >}}

使用主题感知变量的 SVG 示例：

```text
<svg width="150" height="30" viewBox="0 0 150 30" fill="none"
     xmlns="http://www.w3.org/2000/svg">
  <path d="M10 5h30v20H10z" fill={token.colorText} />
  <text x="50" y="20" fill={token.colorText}>My Company</text>
</svg>
```

### 将 SVG 转换为 Base64

将 SVG 文件编码为 Base64 字符串：

```bash
base64 < logo.svg | tr -d '\n'
```

### 示例工作流

```bash
# Encode logos
LOGO_B64=$(base64 < logo.svg | tr -d '\n')
ICON_B64=$(base64 < icon.svg | tr -d '\n')

# Patch the Platform Package
kubectl patch packages.cozystack.io cozystack.cozystack-platform \
  --type merge --server-side \
  --patch "{
    \"spec\": {
      \"components\": {
        \"platform\": {
          \"values\": {
            \"branding\": {
              \"logoSvg\": \"$LOGO_B64\",
              \"iconSvg\": \"$ICON_B64\"
            }
          }
        }
      }
    }
  }"
```

## 验证

应用变更后，验证品牌定制是否已正确配置：

1. **检查平台 Package**：

   ```bash
   kubectl get packages.cozystack.io cozystack.cozystack-platform \
     --output jsonpath='{.spec.components.platform.values.branding}' | jq .
   ```

2. **控制台**：打开控制台 URL，确认徽标、标题、页脚和网站图标已更新。

3. **Keycloak**：打开 Keycloak 登录页面，确认领域显示名称已更新。

{{< note >}}
可能需要强制刷新（Ctrl+Shift+R / Cmd+Shift+R）或清除浏览器缓存才能看到更新后的品牌内容。
{{< /note >}}

## 自定义 Keycloak 主题

如需对 Keycloak 认证页面（登录、注册、账户管理）进行更深度的视觉定制，可以注入打包为容器镜像的自定义主题。

### 主题镜像契约

主题镜像必须在 `/themes/` 目录下包含主题文件，目录结构应遵循标准 [Keycloak 主题格式](https://www.keycloak.org/docs/latest/server_development/index.html#_themes)：

```text
/themes/
  my-brand/
    login/
      theme.properties
      resources/
        css/
        img/
    account/
      theme.properties
```

Pod 启动时，初始化容器会将每个主题镜像中的文件复制到 Keycloak 的 `/opt/keycloak/themes/` 目录。内置的 Keycloak 主题（打包在 JAR 文件中）不受影响。

如果多个主题镜像在同一路径下包含同名文件，列表中靠后的条目优先。

### 配置

自定义主题在 Keycloak 系统组件上配置。编辑 `cozystack.keycloak` Package：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.keycloak
  namespace: cozy-system
spec:
  variant: default
  components:
    keycloak:
      values:
        themes:
          - name: my-brand
            image: registry.example.com/my-keycloak-theme:v1.0
```

应用变更：

```bash
kubectl apply --server-side --filename keycloak-package.yaml
```

### 主题字段

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `name` | 是 | 主题标识符，用作初始化容器名称（会规范化为 DNS-1123 格式）。 |
| `image` | 是 | 在 `/themes/` 下包含主题文件的容器镜像。 |

### 私有镜像仓库

如果主题镜像存放在私有镜像仓库中，请添加 `imagePullSecrets`：

```yaml
keycloak:
  values:
    themes:
      - name: my-brand
        image: private-registry.example.com/my-keycloak-theme:v1.0
    imagePullSecrets:
      - name: my-registry-secret
```

引用的 Secret 必须位于 `cozy-keycloak` 命名空间中。

### 启用自定义主题

部署主题镜像后，在 Keycloak 中启用它：

1. 打开 Keycloak 管理控制台。
2. 导航至 **Realm Settings** > **Themes**。
3. 为所需的主题类型（login、account、email 或 admin）从下拉菜单中选择你的自定义主题。
4. 保存更改。

## 从 v0 迁移

在 Cozystack v0 中，品牌定制通过 `cozy-system` 命名空间下独立的 `cozystack-branding` ConfigMap 进行配置。在 v1 中不再使用此 ConfigMap。[迁移脚本](/docs/v1.7/operations/upgrades/#step-3-generate-the-platform-package)会自动将旧 ConfigMap 中的值转换到平台 Package 的 `branding` 字段中。

如果你此前使用了 ConfigMap 方式，无需手动迁移——升级流程会自动完成转换。
