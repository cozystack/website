---
title: 如何在租户集群中迁移 etcd 副本
linkTitle: 迁移 etcd 副本
description: 了解如何迁移租户 Kubernetes 集群所使用的租户 etcd 集群副本。
weight: 100
source_digest: sha256:198a4f90b17d79bf8039e3f7f8d4d7d294cbd8b935df1d5f6e91d40da8262392
l10n: mt
translation_review: auto-reviewed
---

租户（Tenant）Kubernetes 集群使用的是各自独立的 etcd 集群，而非管理集群使用的 etcd。
这些 etcd 集群部署在租户中，并可供部署在该租户及其子租户中的托管 Kubernetes 集群使用。

出于维护需要，可以在节点之间迁移租户 etcd 集群的副本。
目前，租户 etcd 集群的管理操作尚未实现自动化，
但该任务可以手动完成。

首先，你需要为 `kubectl` 安装 `kubectl-etcd` 插件：

```bash
go install github.com/aenix-io/etcd-operator/cmd/kubectl-etcd@latest
```

现在即可管理 etcd 副本。
下面的示例脚本会先从 etcd 集群中移除 `etcd-2` 副本，然后再将其重新加入。

```bash
# tenant which the etcd cluster belongs to
NAMESPACE=tenant-demo
# etcd replica
RM=etcd-2
POD=$(kubectl get pod -n "$NAMESPACE" -l app.kubernetes.io/name=etcd --no-headers | awk '$2 == "1/1" && $1 != "'$RM'" {print $1; exit;}')
RMID=$(kubectl etcd -n $NAMESPACE -p $POD members | awk '$2 == "'$RM'" {print $1}')

# delete the replica
kubectl delete -n $NAMESPACE pvc/data-$RM pod/$RM
if [ -n $RMID ]; then
  kubectl etcd -n $NAMESPACE -p $POD remove-member "$RMID"
fi

# add the replica back
kubectl etcd -n $NAMESPACE -p $POD add-member "https://$RM.etcd-headless.$NAMESPACE.svc:2380"

kubectl wait --for=condition=ready pod -n $NAMESPACE $RM --timeout=2m

kubectl etcd -n $NAMESPACE -p $RM members
```

要进一步了解租户嵌套和共享服务，请阅读[租户指南](/docs/v1.7/guides/tenants/)。
