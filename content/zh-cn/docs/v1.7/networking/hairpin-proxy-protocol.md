---
title: PROXY-protocol 与回环 NAT 修复
linkTitle: PROXY-protocol 与回环
description: 在 Cozystack 的 ingress-nginx 上启用 PROXY-protocol，并使用内置的 ouroboros 组件修复由此引发的回环 NAT（hairpin-NAT）问题。
weight: 25
source_digest: sha256:55696c1a0dcd8983386fd3ec6038d79c2573a031410c22a7c793c529e28916a3
l10n: mt
translation_review: auto-reviewed
---

## 本文内容

本文介绍在宿主 ingress-nginx 上启用 PROXY-protocol、由此引入的回环 NAT（hairpin-NAT）问题、Cozystack 内置的修复方案（`ouroboros`，即 [`compumike/hairpin-proxy`](https://github.com/compumike/hairpin-proxy) 的 Go 重写版本——参见 [`lexfrei/ouroboros`](https://github.com/lexfrei/ouroboros)）、同时联动两部分的单一平台开关、在租户集群内实现同样修复的单租户插件，以及两个层级上不对称的禁用路径。

## 为何 PROXY-protocol 会破坏集群内部流量

当上游四层（L4）负载均衡器（云厂商 LB、hcloud-CCM、F5、MetalLB 前端 HAProxy 等）在发往 ingress-nginx 的每个连接前附加 [PROXY-protocol v1 报头](https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt)时，ingress-nginx 需要配置 `use-proxy-protocol: "true"`，从而仅接受带有该报头的连接。此时外部流量正常工作。

但集群内部流量会中断。当 Pod 解析集群自身的公网域名（例如 cert-manager HTTP-01 自检、内部通过公网 DNS 发起的 `https://` 调用、Argo CD 访问自身等）时，CoreDNS 会返回 LoadBalancer IP。kube-proxy 或 Cilium-KPR 识别到该 LB IP 后会直接短路到本地 Service，绕过了上游负载均衡器。连接到达 ingress-nginx 时**缺少**其要求携带的 PROXY 报头，于是 ingress-nginx 直接关闭连接。回环访问就这样静默失败了。

对于前置由外部 CCM 管理的代理型 LB 的集群，上游方案是 [KEP-1860](https://kubernetes.io/blog/2023/12/18/kubernetes-1-29-feature-loadbalancer-ip-mode-alpha/)（`status.loadBalancer.ingress[].ipMode: Proxy`）。但这**不**适用于 Cozystack 的默认配置：在启用 `kubeProxyReplacement: true` 并由 Cilium 通告 LB IP 时，一旦 `ipMode != VIP`，Cilium 会直接丢弃整个 LB 前端，导致该 Service 的集群内外流量全部中断。因此，Cozystack 采用 ouroboros 来解决该问题。

## ouroboros 的修复原理

ouroboros 是一个轻量的集群内控制器，负责监听 `Ingress`（以及可选的 `Gateway` / `HTTPRoute`）中的主机名，并重写集群内部 DNS，使这些主机名解析到一个集群内轻量代理；该代理会先附加 PROXY-protocol 报头，再将连接转发给 ingress-nginx。它由两个协同工作的部分组成：

- **控制器**：监听 Ingress / Gateway 资源，向 CoreDNS 添加 `rewrite name <host> ouroboros-proxy.…svc.cluster.local.` 规则；
- **TCP 代理**：监听 8080/8443 端口，附加 PROXY-protocol v1 报头并转发至真正的 ingress-nginx Service。

Cozystack 根据层级不同采用两种运行模式：

| 层级 | 模式 | ouroboros 写入的内容 |
| --- | --- | --- |
| 宿主控制平面 | `coredns` | 直接写入运行中的 `kube-system/coredns` Corefile，位于 `# === BEGIN ouroboros (do not edit by hand) ===` 标记之间。宿主 CoreDNS 由 Talos 管理且不含 `import` 指令，因此另一种模式在宿主层会静默失效。 |
| Tenant Kubernetes 集群 | `coredns-import` | 仅将插件级别的 `rewrite name` 行写入 `kube-system/coredns-custom` ConfigMap 的 `ouroboros.override` 键中；该 ConfigMap 由 cozystack-coredns chart 提供，并通过 `import /etc/coredns/custom/*.override` 引入 Corefile。ouroboros 绝不触碰 chart 渲染的 Corefile，因此不会在每次 Flux 调谐时与 chart 产生竞争。 |

## 在宿主层启用

只需一个平台开关，即可同时在宿主 ingress-nginx 上启用 PROXY-protocol **并**自动部署宿主侧 ouroboros：

```yaml
publishing:
  proxyProtocol: true
```

默认值为 `false`——未运行 PROXY-protocol 的集群不会新增任何资源、RBAC 变更或行为变化。

### 上游负载均衡器前置条件

该开关不会替你配置位于 ingress-nginx 前端的四层负载均衡器——它位于集群之外（云厂商 LB、F5、MetalLB + HAProxy、hcloud-cloud-controller-manager 等）。在开启该开关之前，上游 LB **必须**已经开始注入 PROXY-protocol v1 报头。

PROXY-protocol 帧是从上游 LB 发往 ingress-nginx 的（LB 向后端建立新的 TCP 连接并在该连接开头附加报头帧），而不会返回给原始客户端——因此在笔记本电脑上用 `nc` 永远看不到它。以下提供两种实用的验证方式，任选其一：

- **在开启开关之前**，在运行 ingress-nginx 的节点上执行 `tcpdump --interface any port 80 or port 443 -A`，观察来自 LB 的入站 TCP 流量开头是否出现 `PROXY TCP4 …\r\n` 帧。若出现该帧，说明 LB 已在注入，可安全开启开关。
- 在**完成 LB 侧变更之后**、**开启 `publishing.proxyProtocol` 之前**发起任意外部 HTTP 请求，并查看 ingress-nginx 日志（`kubectl --namespace cozy-ingress-nginx logs deploy/ingress-nginx-controller`）是否出现 `client sent invalid proxy protocol header`——该错误表明 LB 已开始注入 PROXY 帧而 ingress-nginx 尚未开启接收，正是此开关要解决的过渡状态。相反，如果在开启开关后出现 `broken header` 日志（说明 LB **并未**注入），则表明前置条件并未满足，应立即回滚。

如果未满足此前置条件，一旦开启开关，所有发往 ingress-nginx 的外部请求都会立即中断。若两种验证方式均未观测到 PROXY 帧，请先修复上游 LB，再修改 `publishing.proxyProtocol`。

### Talos 重新渲染的抖动窗口

宿主 CoreDNS 是由 Talos 管理的 Deployment；ouroboros 会在 BEGIN/END 标记之间原地修改其运行中的 Corefile。当执行 Talos 机器配置推送或升级时，Corefile 会被重新渲染并覆盖这些标记——在控制器重新应用该代码块之前，会出现一个 ouroboros 调谐周期的抖动窗口（chart 默认 `controller.resync: 10m`，上限为下一次 Ingress/Gateway 事件发生之时）。窗口期间发生的任意 Ingress 或 Gateway 事件都会提前触发调谐，从而缩短该窗口。在该窗口期内，集群内部对回环域名的 DNS 解析会短暂返回上游 LB IP 而非代理 ClusterIP，其失败表现与未安装 ouroboros 时的内部回环失败相同（kube-proxy 短路重新生效，不带 PROXY 报头的请求到达 ingress-nginx 后被拒绝）。这一行为在可接受范围内，但在执行 Talos 滚动更新时值得留意。

### cozystack-coredns 包装层

Cozystack 对上游 `coredns/helm-charts` 包进行了薄包装：在 Corefile 的 `.:53` server 块中加入 `import /etc/coredns/custom/*.override` 指令，并让 CoreDNS Deployment 将一个空的 `coredns-custom` ConfigMap 挂载到 `/etc/coredns/custom/`（设置了 `optional: true`）。包装模板渲染该 ConfigMap 时**完全不包含 `data:` 字段**——因此 Helm 在每次调谐执行三方合并时没有模板侧的键需要比对，ouroboros 在运行时写入 API 服务器的 `data.ouroboros.override` 会在每次 chart 升级后完好保留。同一 ConfigMap 上的 `helm.sh/resource-policy: keep` 注解解决的是另一类较弱的问题：它仅阻止 `helm uninstall` 删除 ConfigMap，并不能防止 chart 升级清空字段。该不变量通过 `packages/system/coredns/tests/coredns_custom_test.yaml` 中的 `notExists: data` 固定下来——未来任何哪怕只是“为了显式声明”而加上 `data: {}` 的 chart 修改都会在发布前触发断言失败。目前这套机制供**租户** CoreDNS Deployment 使用（ouroboros 在其中以 `coredns-import` 模式运行）；宿主 CoreDNS 由 Talos 管理，不使用此 chart，因此宿主安装改用 `coredns` 模式直接操作运行中的 Corefile。

### 租户中的集群 DNS 域名

ouroboros chart 0.7.0+ 支持两种 `clusterDomain` 解析方式：通过 `controller.clusterDomain` 显式指定，或在运行时从 `/etc/resolv.conf` 自动检测。Cozystack 在租户插件包装层中将 `controller.clusterDomain` 固定为 `cluster.local`，因为自动检测在 Cozystack 租户中会得到错误结果。Tenant kubelet 会将宿主平台的 clusterDomain（通常为 `cozy.local`）作为搜索域注入 Pod 的 `resolv.conf`，而 Kamaji 管理的租户 CoreDNS 实际提供的是租户自身的集群域名（依据 `TenantControlPlane.networkProfile.clusterDomain` 为 `cluster.local`）。自动检测会拼出 `<service>.<namespace>.svc.cozy.local.`，租户 CoreDNS 并不解析该域名，从而导致代理的 `/readyz` 一直返回 NXDOMAIN。固定为 `cluster.local` 与租户 CoreDNS 的实际服务域名一致，控制器将输出 `--proxy-fqdn=<service>.<namespace>.svc.cluster.local.`。

使用非默认租户集群域名（如集群联邦、自定义 Kamaji `TenantControlPlane.networkProfile.clusterDomain` 等）的 Tenant 运维人员，可在 `Kubernetes` CR 中通过 `addons.ouroboros.valuesOverride.ouroboros.controller.clusterDomain` 进行覆盖。chart 会遵循该覆盖值并输出 `--proxy-fqdn=<service>.<namespace>.svc.<cluster-domain>.`。此处切勿使用 `_cluster.cluster-domain`（Cozystack 平台宿主侧的约定值，通常为 `cozy.local`）：该值反映的是宿主平台的 clusterDomain，而非租户 CoreDNS 服务的域名。

## 在租户层启用

如果租户运行了自己的带 PROXY-protocol 的 ingress-nginx，则需要在租户集群内部部署 ouroboros。可通过单租户 `Kubernetes` CR 上的 `addons.ouroboros` 开关启用该 chart：

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: production
  namespace: tenant-acme
spec:
  addons:
    ingressNginx:
      enabled: true
      hosts: [acme.example.org]
      valuesOverride:
        ingress-nginx:
          controller:
            config:
              use-proxy-protocol: "true"
              use-forwarded-headers: "true"
              compute-full-forwarded-for: "true"
              real-ip-header: proxy_protocol
              enable-real-ip: "true"
              # SECURITY: when use-forwarded-headers is on, ALWAYS pair it with
              # proxy-real-ip-cidr scoped to the upstream LB's CIDR. Without
              # that pairing, any client can spoof X-Forwarded-For and
              # bypass IP-based controls. The host platform deliberately
              # omits use-forwarded-headers / compute-full-forwarded-for
              # for this reason — turn them on at the tenant only when you
              # have a paired CIDR.
              # proxy-real-ip-cidr: "10.0.0.0/24"
    ouroboros:
      enabled: true
```

在将 `enabled` 改回 `false` 之前，请先阅读下文[禁用路径](#disable-path)——ouroboros 写入租户 CoreDNS 的重写块在异常情况下可能不会被自动清理。

启用 `addons.ouroboros.enabled: true` 要求同时启用 `addons.ingressNginx.enabled: true`，否则租户 chart 会在渲染阶段报出明确错误——缺少 ingress-nginx 时回环修复无从谈起，与其让插件静默空转增加排查难度，不如在渲染阶段直接报错。如果你确实需要 ouroboros 插件，请先开启 ingress-nginx。与宿主开关不同，租户插件**不会**自动在租户 ingress-nginx 上启用 PROXY-protocol——`use-proxy-protocol` / `use-forwarded-headers` / `real-ip-header` 配置需要通过 `valuesOverride` 手动配置，因为不同租户的上游 LB 架构各不相同（有的从 Cozystack 宿主负载均衡器接收 PROXY 帧，有的则来自租户专属边缘层）。未启用 PROXY-protocol 时 ouroboros 不起作用，保持关闭即可节省资源。

## 禁用路径

两个层级的禁用流程在设计上存在差异。宿主路径设有一个渲染期确认门禁（`publishing.proxyProtocolAcknowledgeUnclean`），因为平台 Package CR 上的 `helm.sh/resource-policy: keep` 会导致“停止渲染但仍保留安装”的不对称状态，若事后才发现十分危险。租户路径则**没有**该门禁——将 `addons.ouroboros.enabled: false` 会直接触发 `helm uninstall`，chart 的删除前钩子（pre-delete hook）会在卸载过程中自动完成清理，且 Cozystack 租户模板刻意省略了基于 `lookup` 的渲染守卫（如果针对残留 HelmRelease 设卡，反而会卡死常规禁用流程：父模板渲染先于 helm-controller 应用缺失子资源的差异，因此切换开关瞬间 `lookup` 总会查到残留对象）。

**宿主范围。** 将 `publishing.proxyProtocol` 从 `true` 改为 `false` 会触发两件事：

- ingress-nginx 侧：下一次调谐会重新渲染 `cozystack.ingress-application`，移除 `use-proxy-protocol` / `real-ip-header` / `enable-real-ip`（Cozystack 在宿主层刻意不设置 `use-forwarded-headers` 或 `compute-full-forwarded-for`：缺少配套的 `proxy-real-ip-cidr` 时，这些键会让任意上游代理伪造 `X-Forwarded-For`）。ingress-nginx 将不再接受 PROXY-protocol 报头。**如果此时上游四层 LB 仍在附加 PROXY 帧，发往 ingress-nginx 的所有外部请求都会立即中断，直到 LB 同步完成修改。** 请先关闭 LB 侧注入，再关闭此开关。
- ouroboros 侧：平台不再渲染 `cozystack.ouroboros` Package CR，但所有 Package CR 都带有 `helm.sh/resource-policy: keep`。Helm 会将已有 Package 保留在集群中，ouroboros 继续运行，运行中的 Corefile 重写块也会继续指向仍在运行的 `ouroboros-proxy` Service。仅关闭该开关**不会**卸载 ouroboros。

当集群中仍存在 `cozystack.ouroboros` Package CR 时，平台会拒绝直接渲染单纯关闭开关的配置——`helm template` / `helm upgrade` 会快速失败，并在报错中指向 `kubectl delete package.cozystack.io cozystack.ouroboros`（触发 Helm 卸载及 chart 的删除前清理钩子）以及确认字段。内置 chart 包含删除前钩子（`charts/ouroboros/templates/coredns-cleanup-hook.yaml`），在 Helm 真正卸载该 chart 时会自动静默控制器并用 `sed` 移除 `kube-system/coredns` 中的 `# === BEGIN ouroboros … END ouroboros ===` 代码块——正常禁用流程下，运维人员**无需**手动执行 `sed` 清理脚本。完整的宿主禁用顺序如下：

1. 关闭上游 LB 的 PROXY-protocol 注入（保障外部流量的前置条件）。
2. 执行 `kubectl delete package.cozystack.io cozystack.ouroboros` 删除 Package CR。这会触发 Helm 卸载，进而执行 chart 的删除前钩子并自动修补 `kube-system/coredns`。将该名称加入 `bundles.disabledPackages` **并非**等效替代方案：`disabledPackages` 不会移除已经安装的组件，它仅阻止平台 chart 继续渲染该 Package 清单，而 `helm.sh/resource-policy: keep` 会使集群中的 Package 及其拥有的 HelmRelease 原封不动地留在集群中。ouroboros 会继续运行，删除前钩子不会触发，任何平台 values 变更也不会作用于它。
3. 在平台 values 中设置 `publishing.proxyProtocol: false`。此时渲染守卫通过（第 2 步之后对 `cozystack.ouroboros` 的 `lookup` 返回空），`publishing.proxyProtocolAcknowledgeUnclean` 可保持默认 `false`。

如果运维人员确有理由在删除 Package CR **之前**先将 `publishing.proxyProtocol` 设为 `false`（例如无法带内执行 `kubectl delete` 的严格 GitOps 流程、并行回滚等），可在同一次提交中一并设置 `publishing.proxyProtocolAcknowledgeUnclean: true`，随后另行触发 Package 删除。待集群清理完成并经过一个调谐周期后，再将 `proxyProtocolAcknowledgeUnclean` 改回 `false`。这只是应急通道，而非推荐路径——上述分步顺序可让确认标志始终保持默认，避免来回修改。

下文的宿主清理方案是手动兜底措施，仅用于极少数 chart 删除前钩子未能成功执行的情况（例如控制器 Pod 陷入 CrashLoop 导致静默步骤受阻、ConfigMap RBAC 漂移、或 Helm 卸载在钩子运行前中断）。仅当自动路径失败且删除包后 `kube-system/coredns` 中仍残留 BEGIN/END 块时才需使用。

**已知边界情况**：在关闭开关前就删除 Package CR 的运维人员会完全绕过渲染守卫（`lookup` 返回空，平台正常渲染）。该路径通常安全——`kubectl delete package` 会触发 Helm 卸载，chart 的删除前钩子会在退出时修补 Corefile。唯一的隐患是钩子本身失败（控制器卡死、RBAC 漂移、钩子超时）而运维人员未能察觉。因此，确认门禁属于纵深防御，而非绝对防线。

**Tenant 范围。** 将 `addons.ouroboros.enabled` 从 `true` 改为 `false` 会停止渲染该 HelmRelease，Flux 将在下一次租户侧调谐时卸载该 chart。上述宿主范围提到的 `helm.sh/resource-policy: keep` 注解位于平台 Package CR 上，在租户侧**不生效**，因此禁用操作确实会删除工作负载而不仅是停止渲染。Helm 卸载同样会触发租户侧的 chart 删除前钩子：在控制器 Pod 退出前，自动将 `kube-system/coredns-custom` 中的 `ouroboros.override` 键置空。完整的租户禁用只需一步：

1. 在租户 `Kubernetes` CR 中设置 `addons.ouroboros.enabled: false`。Flux 会执行 `helm uninstall`，chart 的删除前钩子会自动修补 `kube-system/coredns-custom`。

如果 chart 的删除前钩子未能执行（控制器 Pod 陷入 CrashLoop、ConfigMap RBAC 漂移、Job 超时，或在删除 HelmRelease 时其处于挂起状态导致卸载步骤及钩子被完全跳过），表现为租户 `kube-system/coredns-custom` ConfigMap 中残留指向已删除 Service 的陈旧重写规则。此时可使用租户管理员 kubeconfig 执行下文的租户清理方案恢复。

单独开关 `addons.ouroboros` 不会影响 Tenant ingress-nginx——租户 Ingress 上的 PROXY-protocol 通过 `valuesOverride` 手动配置，会保持运维人员设定的状态不变。

### 宿主清理方案（兜底）

本方案仅作为极少数情况下 chart 删除前钩子未能成功执行时的手动兜底手段（自动执行钩子的正常路径见上文宿主禁用顺序）。前置条件：可在操作机上使用指向宿主 kubeconfig 的 `kubectl`，以及 `jq` 和 `sed`。代码块以 `# === BEGIN ouroboros (do not edit by hand) ===` 和 `# === END ouroboros ===` 为边界（`(do not edit by hand)` 仅出现在 BEGIN 行）。下述 `sed` 区间采用两端前缀匹配，无论行尾格式如何均可正确匹配。

```bash
# === BEGIN cleanup-recipe ===
existing=$(kubectl --namespace kube-system get configmap coredns \
  --output jsonpath='{.data.Corefile}')
cleaned=$(printf '%s\n' "$existing" \
  | sed '/# === BEGIN ouroboros/,/# === END ouroboros/d')
kubectl --namespace kube-system patch configmap coredns \
  --type merge \
  --patch "$(jq --null-input --arg c "$cleaned" \
      '{data: {Corefile: $c}}')"
kubectl --namespace kube-system rollout restart deployment/coredns
# === END cleanup-recipe ===
```

该方案使用 JSON merge-patch，可完整保留 `coredns` ConfigMap 上的标签、注解及其他数据键（包括所有 Talos 管理的元数据）。

### Tenant 清理方案（兜底）

本方案仅作为极少数情况下 chart 删除前钩子未能自行清空 `ouroboros.override` 键时的手动兜底手段（租户正常路径由 chart 自动清理，无需运行手动脚本）。前置条件：指向租户管理员 kubeconfig 的 `kubectl`（无需 `jq` 或 `sed`，租户方案只需一条 patch 命令）。在禁用失败后运行此命令即可将 ConfigMap 恢复为干净状态。

```bash
kubectl --kubeconfig <tenant-admin-kubeconfig> --namespace kube-system patch \
  configmap coredns-custom --type merge \
  --patch '{"data":{"ouroboros.override":null}}'
```

`ouroboros.override` 是 ouroboros 在 `coredns-custom` 中拥有的唯一键；将其置为 `null` 不会影响其他任何键（运维人员自定义的 `*.override` 片段或未来的 Cozystack 新增项）。

## 离线环境运维须知

ouroboros 的 chart 和镜像直接从上游 `lexfrei/ouroboros` 仓库拉取，并未镜像到 `ghcr.io/cozystack/*` 下。离线环境运维人员必须额外同步以下两个位置：

- `oci://ghcr.io/lexfrei/charts/ouroboros:<version>`（chart，其摘要锁定在 `packages/system/ouroboros/Makefile` 的 `OUROBOROS_CHART_DIGEST=sha256:…` 中——请从所镜像 Cozystack 发行版的 Makefile 中读取确切的 `OUROBOROS_CHART_VERSION` 和 `OUROBOROS_CHART_DIGEST` 值）；
- `ghcr.io/lexfrei/ouroboros:<version>@sha256:…`（镜像，其摘要锁定在 `packages/system/ouroboros/values.yaml` 的 `image.tag` 中——请将此完整引用提供给 `regsync` / `crane copy` / `skopeo copy`）。

Cozystack 的镜像引用包含上述 `@sha256:…` 摘要。镜像同步工具必须端到端保留该摘要（`regsync`、`crane copy`、`skopeo copy` 的默认行为），或者在同步后从 `values.yaml` 中移除 `@sha256:…` 摘要锁定——否则 kubelet 会按上游摘要拉取，因在本地镜像仓库标签下找不到匹配摘要而报 `ErrImagePull`。

## 为何 Cozystack 默认不使用 KEP-1860

在 Cozystack 默认的 `kubeProxyReplacement: true` 配置下，只要 `ipMode != VIP`，Cilium 就会彻底丢弃 LB 前端，导致通过 L2/BGP 通告 IP 的 Service 入站流量全部中断。KEP-1860 的 `Proxy` 模式专为前置外部 CCM 托管代理型 LB（由 LB 自身处理连接）的集群设计，与 Cozystack 默认交付的网络模型并不一致。对于 Cozystack 默认采用的 L2/BGP 通告拓扑，ouroboros 才是正确的解决方案。
