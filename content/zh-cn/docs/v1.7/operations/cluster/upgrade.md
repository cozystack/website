---
title: 升级 Cozystack 与升级后检查
linkTitle: 升级 Cozystack
description: 升级 Cozystack 系统组件。
weight: 10
aliases:
- /docs/v1.7/upgrade
- /docs/v1.7/operations/upgrade
source_digest: sha256:c5ac4599b90bc076db56b8f40841810842abec6ff9d492176b09b81272829910
l10n: mt
translation_review: auto-reviewed
---

## 关于 Cozystack 版本

Cozystack 采用分阶段发布流程，在开发过程中兼顾稳定性与灵活性。

发布版本分为三类：

-   **Alpha、Beta 与候选版本（RC）**——用于最终测试与验证的预览版本（例如 `v0.42.0-alpha.1` 或 `v0.42.0-rc.1`）。
-   **稳定版本**——功能完整且经过充分测试的常规版本（例如 `v0.42.0`）。
    此类版本通常会引入新特性、更新依赖，并可能包含 API 变更。
-   **补丁版本**——基于独立发布分支在稳定版本之后推出的纯缺陷修复更新（例如 `v0.42.1`）。

强烈建议在生产环境中仅安装稳定版本和补丁版本。

完整版本列表请参阅 GitHub 上的[发布页面](https://github.com/cozystack/cozystack/releases)。

如需进一步了解 Cozystack 发布流程，请阅读 [Cozystack 发布工作流](https://github.com/cozystack/cozystack/blob/main/docs/release.md)。

## 升级 Cozystack

在升级到新的次版本之前，请务必阅读沿途跨越的每一个次版本的升级说明，例如[从 v1.6 升级到 v1.7](/docs/v1.7/operations/cluster/upgrade-to-v1.7/)。部分变更需要在升级开始前提前操作。

### 1. 检查集群状态

升级前，请按照以下步骤检查 Cozystack 集群的当前状态：

- [故障排查检查清单](/docs/v1.7/operations/troubleshooting/#troubleshooting-checklist)

确保平台 Package 处于健康状态并包含预期配置：

```bash
kubectl get packages.cozystack.io cozystack.cozystack-platform -o yaml
```

### 2. 保护关键资源

升级前，为 `cozy-system` 命名空间和 `cozystack-version` ConfigMap 添加 `helm.sh/resource-policy=keep` 注解，防止 Helm 在升级过程中删除它们：

```bash
kubectl annotate namespace cozy-system helm.sh/resource-policy=keep --overwrite
kubectl annotate configmap -n cozy-system cozystack-version helm.sh/resource-policy=keep --overwrite
```

{{% alert color="warning" %}}
**此步骤为必需操作。** 如果没有这些注解，移除或升级 Helm 安装程序发布可能会删除 `cozy-system` 命名空间及其中的所有资源。
{{% /alert %}}

### 3. 预拉取新镜像（可选）

默认情况下，Talos Linux 将 `/var/lib/etcd` 和 `/var/lib/containerd` 作为目录存放在同一个 `EPHEMERAL` 卷上，且其 kubelet 会并行拉取镜像。
升级期间大量平台组件会同时重启，导致每个节点在同一时间拉取并解压新镜像。
如果这使 etcd leader 的磁盘写入延迟过长，etcd 会记录 `slow fdatasync` 和 `failed to send out heartbeat on time`，其他成员随之选举新的 leader，而在每次选举期间发往 Kubernetes API 的请求都会停滞。
在升级前逐个节点预先拉取新镜像，可以将这部分负载从滚动更新中分离出去。

根据集群当前运行的 Cozystack 镜像生成新镜像列表。
将 `FROM` 设为当前已安装的版本，将 `TO` 设为目标版本。

```bash
FROM=v1.6.4
TO=v1.6.5
kubectl get pods --all-namespaces --output json \
  | jq --raw-output '.items[].spec | (.initContainers // [])[], .containers[] | .image' \
  | grep -E "^ghcr.io/cozystack/cozystack/[^:]+:${FROM}(@|$)" \
  | sed -E "s/:${FROM}(@sha256:[0-9a-f]+)?$/:${TO}/" \
  | sort -u > images.txt
```

该列表涵盖标签中带有 Cozystack 版本号的镜像。
如需同时预拉取该版本中变更的其他镜像，请手动将其添加到 `images.txt`。

查找 etcd leader。
`MEMBER` 与 `LEADER` 列相匹配的即为 leader 节点。

```bash
talosctl --nodes <node1>,<node2>,<node3> etcd status
```

然后依次在每个控制平面节点上拉取镜像，最后再在 leader 节点上执行。
不运行 etcd 的节点可以跳过此步骤。

```bash
while read -r image; do
  talosctl --nodes <node> image pull --namespace cri "$image"
done < images.txt
```

在切换到下一个节点之前，再次运行 `etcd status`，确认 leader 和 `RAFT TERM` 均未变化，且该节点的 etcd 日志中没有新增 `slow fdatasync` 警告。

```bash
talosctl --nodes <node> logs etcd | grep 'slow fdatasync'
```

在 leader 节点上拉取镜像仍可能延迟其心跳。
为避免此问题，请在 leader 节点拉取镜像前，先将 leader 角色转移到已拉取完镜像的节点。

```bash
talosctl --nodes <leader-node> etcd forfeit-leadership
```

预拉取完成后请尽快开始升级。
在滚动更新之前，预拉取的镜像处于未使用状态；当磁盘使用率超过 kubelet 的垃圾回收阈值（默认为 85%）时，kubelet 会清理未使用的镜像。

### 4. 升级 Cozystack Operator

将 Cozystack Operator 的 Helm release 升级至目标版本：

{{< reuse-values-warning >}}

```bash
helm upgrade cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system
```

可以查看 Operator 日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator -f
```

### 5. 升级后检查集群状态

```bash
kubectl get pods -n cozy-system
kubectl get hr -A | grep -v "True"
```

如果 Pod 状态显示异常，请查看日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator --previous
```

为确保所有组件均运行正常，请再次执行以下清单中的检查步骤：

- [故障排查检查清单](/docs/v1.7/operations/troubleshooting/#troubleshooting-checklist)
