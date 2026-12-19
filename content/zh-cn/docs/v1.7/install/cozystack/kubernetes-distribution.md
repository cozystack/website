---
title: 构建自有平台（BYOP）
linkTitle: 构建自有平台
description: 使用 cozypkg 命令行工具按需安装组件，借助 Cozystack 构建自有平台。
weight: 20
source_digest: sha256:48abeebe6bc6c894e704d4675bf671d30efd07bae9c4b427ab6646cdbec2795a
l10n: mt
translation_review: auto-reviewed
---

## 概述

Cozystack 支持以 BYOP（Build Your Own Platform，构建自有平台）模式运行——类似于 Linux 发行版允许你仅安装所需的软件包。
无需部署包含全部组件的完整平台，你可以从 Cozystack 包仓库中按需选择安装所需组件。

此方案适用于以下场景：

-   你已有现成的 Kubernetes 集群，仅需其中某些特定组件（例如 PostgreSQL Operator 或监控组件）。
-   你的集群已配置好网络（CNI）和存储，不希望交由 Cozystack 管理。
-   你希望完全掌控要安装哪些组件以及它们的配置方式。

该工作流依赖于 Cozystack Operator 管理的两种 Kubernetes 资源：

-   **PackageSource**——描述包仓库以及每个包可用的变体。
-   **Package**——声明以指定变体安装某个包，并可附带自定义配置值。

`cozypkg` 命令行工具为操作这些资源提供了便捷的接口，支持列出可用包、解析依赖关系以及交互式安装包。


## 1. 安装 Cozystack Operator

使用 Helm 从 OCI 仓库安装 Cozystack Operator：

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system \
  --create-namespace
```

将 `X.Y.Z` 替换为所需的 Cozystack 版本。
可在 [Cozystack 发布页面](https://github.com/cozystack/cozystack/releases)查看可用版本。

如果你在非 Talos 的 Kubernetes 发行版（k3s、kubeadm、RKE2 等）上安装，请设置 Operator 变体：

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system \
  --create-namespace \
  --set cozystackOperator.variant=generic \
  --set cozystack.apiServerHost=<YOUR_API_SERVER_IP> \
  --set cozystack.apiServerPort=6443
```

Operator 会安装 FluxCD（以 all-in-one 模式运行，无需 CNI 即可工作），并创建初始的 `cozystack.cozystack-platform` PackageSource。

此时集群中仅存在一个 PackageSource：

```bash
kubectl get packagesource
```

```console
NAME                           VARIANTS                      READY   STATUS
cozystack.cozystack-platform   default,isp-full,isp-full...  True    ...
```


## 2. 安装 cozypkg

使用 Homebrew 安装 `cozypkg` 命令行工具：

```bash
brew tap cozystack/tap
brew install cozypkg
```

其他平台的预编译二进制文件可在 [GitHub 发布页面](https://github.com/cozystack/cozystack/releases)获取。


## 3. 安装平台 Package

第一步是以 `default` 变体安装 `cozystack-platform` 包。
该变体不会安装任何组件，仅负责注册 Cozystack 仓库中所有可用包的 PackageSource。

```bash
cozypkg add cozystack.cozystack-platform
```

工具将提示你选择变体，请选择 `default`：

```console
PackageSource: cozystack.cozystack-platform
Available variants:
  1. default
  2. isp-full
  3. isp-hosted
  4. isp-full-generic
  5. isp-slim
  6. isp-slim-generic
  7. isp-hosted-slim
Select variant (1-7): 1
```

平台包安装完成后，其余所有 PackageSource 即变为可用：

```bash
cozypkg list
```

```console
NAME                                VARIANTS                      READY   STATUS
cozystack.cert-manager              default                       True    ...
cozystack.cozystack-platform        default,isp-full,isp-full...  True    ...
cozystack.ingress-nginx             default                       True    ...
cozystack.linstor                   default                       True    ...
cozystack.metallb                   default                       True    ...
cozystack.monitoring                default                       True    ...
cozystack.networking                noop,cilium,cilium-kilo,...   True    ...
cozystack.postgres-operator         default                       True    ...
...
```


## 4. 安装包

使用 `cozypkg add` 安装任意可用包。该工具会自动解析依赖，并提示你为每个需要安装的包选择变体。

```bash
cozypkg add <package-name>
```

例如，安装一个依赖网络组件的包时，`cozypkg` 会自动检测依赖关系、显示已安装的包，并要求你为每个缺失的依赖选择变体。

### 网络变体

`cozystack.networking` 包提供多种变体以适配不同环境：

| 变体 | 说明 |
|:--------|:------------|
| `noop` | 不安装任何组件。当集群已配置好网络（例如已有 CNI 和 kube-proxy）时使用。 |
| `cilium` | 适用于 Talos Linux 集群的 Cilium CNI。 |
| `cilium-generic` | 适用于通用 Kubernetes 发行版（k3s、kubeadm、RKE2）的 Cilium CNI。 |
| `kubeovn-cilium` | 适用于 Talos Linux 的 Cilium + KubeOVN。完整虚拟化功能（如实时迁移）必需。 |
| `kubeovn-cilium-generic` | 适用于通用 Kubernetes 发行版的 Cilium + KubeOVN。 |
| `cilium-kilo` | 基于 WireGuard 集群网格的 Cilium + Kilo。 |

如果你的集群已配置好 CNI 插件，请选择 `noop`。
由于大多数其他包都依赖网络组件，`noop` 变体可在不安装任何内容的情况下满足该依赖。

### 查看已安装的包

查看当前已安装的包及其变体：

```bash
cozypkg list --installed
```

```console
NAME                           VARIANT   READY   STATUS
cozystack.cozystack-platform   default   True    ...
cozystack.networking           noop      True    ...
cozystack.cert-manager         default   True    ...
```


## 5. 覆盖组件配置值

每个包由一个或多个组件（Helm chart）组成。你可以直接编辑 Package 资源来覆盖特定组件的配置值。

Package 规约支持 `components` 映射表，用于为各个组件指定配置值：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.metallb
spec:
  variant: default
  components:
    metallb:
      values:
        metallb:
          frrk8s:
            enabled: true
```

应用该资源：

```bash
kubectl apply -f metallb-package.yaml
```

要查找某组件的可用配置项，请参阅 [Cozystack 仓库](https://github.com/cozystack/cozystack/tree/main/packages/system)中对应的 `values.yaml` 文件。

你也可以启用或禁用包内的单个组件：

```yaml
spec:
  components:
    some-component:
      enabled: false
```


## 6. 移除包

移除已安装的包：

```bash
cozypkg del <package-name>
```

该工具会检查反向依赖——如果有其他已安装的包依赖于待移除的包，它会列出受影响的包，并在删除所有相关包之前请求确认。


## 后续步骤

-   了解 [Cozystack 变体](/docs/v1.7/operations/configuration/variants/)及其如何定义包组合。
-   参阅[组件参考](/docs/v1.7/operations/configuration/components/)了解覆盖组件参数的详细信息。
-   如需完整的平台安装，请参阅[平台安装指南](/docs/v1.7/install/cozystack/platform/)。
