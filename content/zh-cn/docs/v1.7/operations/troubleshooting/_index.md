---
title: Cozystack 故障排查指南
linkTitle: 故障排查
description: 本指南介绍检查集群健康状况和发现问题的初步步骤。
weight: 110
aliases:
- /docs/v1.7/troubleshooting
source_digest: sha256:79810ace0d7395175dfb21072725f82592e1e5104f840f658d620f26b84a395a
l10n: mt
translation_review: auto-reviewed
---

本指南介绍检查集群健康状况和发现问题的初步步骤。
页面底部提供了针对各 Cozystack 组件及集群运维各方面的专项故障排查指南链接。

## 故障排查检查清单 {#troubleshooting-checklist}

你可以使用以下命令检查集群的健康状况：

```bash
# === Flux CD ===
# broken Helm Releases are missing
kubectl get hr -A | grep -v True

# === Kubernetes ===
# you have no Nodes that are not in Ready state
kubectl get node

# === LINSTOR ===
alias linstor='kubectl exec -n cozy-linstor deploy/linstor-controller -ti -- linstor'

# LINSTOR nodes are online
linstor node list

# LINSTOR storage-pools are Ok
linstor storage-pool list

# You have no broken resources
linstor resource list --faulty

# === Kube-OVN ===
alias ovn-appctl='kubectl -n cozy-kubeovn exec deploy/ovn-central -c ovn-central -- ovn-appctl' 

# Check Northbound database
ovn-appctl -t /var/run/ovn/ovnnb_db.ctl cluster/status OVN_Northbound

# Check Southbound database
ovn-appctl -t /var/run/ovn/ovnsb_db.ctl cluster/status OVN_Southbound

# make sure that you have
# 1. Same amount of Servers as your control-plane nodes
# 2. IPs are correct
# 3. There are no duplicates (eg. two servers  with the same IP)

# to list your control-plane nodes
kubectl get node -o wide -l node-role.kubernetes.io/control-plane=

# Check that you are not hitting namespace quotas and have resources for an update
kubectl get resourcequota --all-namespaces
```

此外，还可以检查集群中是否存在非运行状态的 Pod：
```bash
kubectl get pod -A | grep -v 'Running\|Completed'
```

## 获取基本信息

你可以执行以下命令查看 Cozystack operator 的日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator -f
```

所有平台组件均通过 Flux CD 的 HelmRelease 进行安装。

你可以查看所有已安装的 HelmRelease：

```console
# kubectl get hr -A
NAMESPACE                        NAME                        AGE    READY   STATUS
cozy-cert-manager                cert-manager                4m1s   True    Release reconciliation succeeded
cozy-cert-manager                cert-manager-issuers        4m1s   True    Release reconciliation succeeded
cozy-cilium                      cilium                      4m1s   True    Release reconciliation succeeded
cozy-cluster-api                 capi-operator               4m1s   True    Release reconciliation succeeded
cozy-cluster-api                 capi-providers              4m1s   True    Release reconciliation succeeded
cozy-dashboard                   dashboard                   4m1s   True    Release reconciliation succeeded
cozy-fluxcd                      cozy-fluxcd                 4m1s   True    Release reconciliation succeeded
cozy-grafana-operator            grafana-operator            4m1s   True    Release reconciliation succeeded
cozy-kamaji                      kamaji                      4m1s   True    Release reconciliation succeeded
cozy-kubeovn                     kubeovn                     4m1s   True    Release reconciliation succeeded
cozy-kubevirt-cdi                kubevirt-cdi                4m1s   True    Release reconciliation succeeded
cozy-kubevirt-cdi                kubevirt-cdi-operator       4m1s   True    Release reconciliation succeeded
cozy-kubevirt                    kubevirt                    4m1s   True    Release reconciliation succeeded
cozy-kubevirt                    kubevirt-operator           4m1s   True    Release reconciliation succeeded
cozy-linstor                     linstor                     4m1s   True    Release reconciliation succeeded
cozy-linstor                     piraeus-operator            4m1s   True    Release reconciliation succeeded
cozy-mariadb-operator            mariadb-operator            4m1s   True    Release reconciliation succeeded
cozy-metallb                     metallb                     4m1s   True    Release reconciliation succeeded
cozy-monitoring                  monitoring                  4m1s   True    Release reconciliation succeeded
cozy-postgres-operator           postgres-operator           4m1s   True    Release reconciliation succeeded
cozy-rabbitmq-operator           rabbitmq-operator           4m1s   True    Release reconciliation succeeded
cozy-redis-operator              redis-operator              4m1s   True    Release reconciliation succeeded
cozy-telepresence                telepresence                4m1s   True    Release reconciliation succeeded
cozy-victoria-metrics-operator   victoria-metrics-operator   4m1s   True    Release reconciliation succeeded
tenant-root                      tenant-root                 4m1s   True    Release reconciliation succeeded
```

正常情况下，所有条目都应显示为 `Ready` 且状态为 `Release reconciliation succeeded`。

## Package 卡在 DependenciesNotReady 状态

如果部分组件包显示 `DependenciesNotReady` 状态：

```console
$ kubectl get pkg -A | grep -v True
NAME                                        VARIANT          READY   STATUS
cozystack.cozystack-basics                  default          False   One or more dependencies are not ready
cozystack.tenant-application                default          False   One or more dependencies are not ready
cozystack.monitoring-application            default          False   One or more dependencies are not ready
```

这通常意味着依赖链中的某个组件包缺失或已被禁用。可按以下步骤排查：

1. **定位根本原因** —— 在 operator 日志中搜索 `"dependency not found"` 消息：

   ```bash
   kubectl logs -n cozy-system deploy/cozystack-operator | grep "dependency not found"
   ```

   日志会显示缺失的具体依赖项，例如：

   ```
   dependency not found, marking as not ready  package=cozystack.monitoring-application  dependency=cozystack.postgres-operator
   ```

2. **检查是否禁用了必需的组件包** —— 部分组件包依赖于其他组件包。如果你禁用了某个被其他组件包依赖的组件包（例如 `cozystack.postgres-operator`），整条依赖链都会被阻塞。

3. **修复问题** —— 重新启用被禁用的组件包；或者如果你确实希望保持其禁用状态，则在受影响的组件包中将其添加到 `ignoreDependencies`：

   ```bash
   kubectl edit pkg cozystack.monitoring-application
   ```

   ```yaml
   spec:
     ignoreDependencies:
       - cozystack.postgres-operator
   ```

## 专项故障排查指南

### 集群引导

请参阅 [Kubernetes 安装故障排查](/docs/v1.7/install/kubernetes/troubleshooting/)。

### 集群维护

#### 从集群中移除故障节点

请参阅[集群维护 > 集群扩缩容](/docs/v1.7/operations/cluster/scaling/)。

### Flux CD

[Flux CD 故障排查](/docs/v1.7/operations/troubleshooting/flux-cd/)。

### Kube-OVN

[Kube-OVN 故障排查](/docs/v1.7/operations/troubleshooting/kube-ovn/)。
