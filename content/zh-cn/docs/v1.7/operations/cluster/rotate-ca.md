---
title: 如何轮转证书颁发机构（CA）
linkTitle: 轮转 CA
description: 如何轮转证书颁发机构（CA）
weight: 110
source_digest: sha256:11c40a92d3fe148d682b51b8dc0a6e29f3afbd61720e9e4d72a3c5f683c02056
l10n: mt
translation_review: auto-reviewed
---


Talos 创建的根证书颁发机构（CA）有效期为 10 年，
所有 Talos 和 Kubernetes API 证书均由这些根 CA 签发。
一般情况下，你几乎不需要轮转 Talos API 和 Kubernetes API 的根 CA 证书和私钥。

仅在以下情况需要轮转根 CA：

- 怀疑私钥已经泄露；
- 希望撤销已泄露的 `talosconfig` 或 `kubeconfig` 对集群的访问权限；
- 每 10 年定期轮转一次。

### 轮转 Talos API 的 CA

要轮转管理集群的 Talos CA，请使用以下命令：

首先以试运行（dry-run）模式预览变更：

```bash
talm -f nodes/node.yaml rotate-ca --talos=true --kubernetes=false
```

然后执行实际轮转：

```bash
talm -f nodes/node.yaml rotate-ca --talos=true --kubernetes=false --dry-run=false
```

轮转完成后，请从 Secret 中重新下载新的 `talosconfig`。

### 轮转管理 Kubernetes 集群的 CA

要轮转管理集群的 Kubernetes CA，请使用以下命令：

首先以试运行（dry-run）模式预览变更：

```bash
talm -f nodes/node.yaml rotate-ca --talos=false --kubernetes=true
```

然后执行实际轮转：

```bash
talm -f nodes/node.yaml rotate-ca --talos=false --kubernetes=true --dry-run=false
```

### 轮转租户（Tenant）Kubernetes 集群的 CA

请参阅：https://kamaji.clastix.io/guides/certs-lifecycle/

```bash
export NAME=k8s-cluster-name
export NAMESPACE=k8s-cluster-namespace

kubectl -n ${NAMESPACE} delete secret ${NAME}-ca
kubectl -n ${NAMESPACE} delete secret ${NAME}-sa-certificate

kubectl -n ${NAMESPACE} delete secret ${NAME}-api-server-certificate
kubectl -n ${NAMESPACE} delete secret ${NAME}-api-server-kubelet-client-certificate
kubectl -n ${NAMESPACE} delete secret ${NAME}-datastore-certificate
kubectl -n ${NAMESPACE} delete secret ${NAME}-front-proxy-client-certificate
kubectl -n ${NAMESPACE} delete secret ${NAME}-konnectivity-certificate

kubectl -n ${NAMESPACE} delete secret ${NAME}-admin-kubeconfig
kubectl -n ${NAMESPACE} delete secret ${NAME}-controller-manager-kubeconfig
kubectl -n ${NAMESPACE} delete secret ${NAME}-konnectivity-kubeconfig
kubectl -n ${NAMESPACE} delete secret ${NAME}-scheduler-kubeconfig

kubectl delete po -l app.kubernetes.io/name=kamaji -n cozy-kamaji
kubectl delete po -l app=${NAME}-kcsi-driver
```

等待 `virt-launcher-kubernetes-*` Pod 重启完成。
之后，重新下载新的 Kubernetes 证书。
