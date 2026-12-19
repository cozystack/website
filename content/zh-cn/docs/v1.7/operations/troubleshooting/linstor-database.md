---
title: 由数据库损坏导致的 LINSTOR CrashLoopBackOff 故障排查
linkTitle: LINSTOR：数据库损坏
description: 说明如何解决因数据库损坏引发的 LINSTOR CrashLoopBackOff 问题。
weight: 110
source_digest: sha256:de92e7dcb6c629dc8f0cd99426169a425e342929309555d8a8f734463872f9fe
l10n: mt
translation_review: auto-reviewed
---

{{% alert color="warning" %}}
⚠️ **仅限高级用户**

本指南面向熟悉底层故障排查和数据恢复操作的有经验用户。
LINSTOR 数据库损坏极为罕见，通常意味着存在严重的底层问题。

**如果在生产环境中遇到此情况，强烈建议联系专业技术支持**，
而非自行尝试修复。错误的操作可能导致永久性数据丢失。
{{% /alert %}}

## 简介

在 Kubernetes 之外运行时，LINSTOR 控制器会使用某种 SQL 数据库（支持多种类型）。
而在 Kubernetes 中，`linstor-controller` 不需要持久卷或外部数据库，
而是将其所有信息作为自定义资源（CR）直接存储在 Kubernetes 控制平面中。
启动时，LINSTOR 控制器会读取所有 CR 并在内存中构建数据库。

这些 CR 位于 `internal.linstor.linbit.com` API 组下：

```bash
kubectl get crds | grep internal.linstor.linbit.com
```

示例输出：
```console
ebsremotes.internal.linstor.linbit.com                        2024-12-28T00:39:50Z
files.internal.linstor.linbit.com                             2024-12-28T00:39:24Z
keyvaluestore.internal.linstor.linbit.com                     2024-12-28T00:39:24Z
layerbcachevolumes.internal.linstor.linbit.com                2024-12-28T00:39:24Z
layercachevolumes.internal.linstor.linbit.com                 2024-12-28T00:39:25Z
layerdrbdresourcedefinitions.internal.linstor.linbit.com      2024-12-28T00:39:24Z
...
```

如果这些 CR 发生损坏，`linstor-controller` 会报错退出并进入 CrashLoopBackOff 状态。
在控制器 Pod 崩溃期间，其他组件仍可正常工作；
即使 satellite 也崩溃了，节点上的 DRBD 依然会继续运行。
但此时无法创建或删除卷。

这些 CR 的可读性不高，但仍可以查明缺失或损坏的条目。
你可以将日志级别设为 `TRACE`，在日志中观察资源加载过程，从而确认问题确实与 CR 有关。

如果 `linstor-controller` 在耗时很长的创建或删除操作期间被重启，就可能导致 CR 数据库损坏。
“耗时很长”也包括操作处于“卡死”状态的情况。
因此，如果发现某个对象无法正常删除，最好先排查原因并协助其完成，而不是直接重启控制器。


## 日志示例

LINSTOR 控制器处于崩溃循环状态：

```bash
# kubectl get pod -n cozy-linstor
linstor-controller-6574668cf9-kjtq5 0/1     CrashLoopBackOff 2 (25s ago)     15d
```

查看日志：

```bash
# kubectl logs -n cozy-linstor linstor-controller-6574668cf9-kjtq5
...
2025-10-31 13:08:36.016 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Initializing the k8s crd database connector
2025-10-31 13:08:36.016 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Kubernetes-CRD connection URL is "k8s"
2025-10-31 13:08:37.674 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Starting service instance 'K8sCrdDatabaseService' of type K8sCrdDatabaseService
2025-10-31 13:08:37.690 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Security objects load from database is in progress
2025-10-31 13:08:37.960 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Security objects load from database completed
2025-10-31 13:08:37.961 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Core objects load from database is in progress
2025-10-31 13:08:38.446 [Main] ERROR LINSTOR/Controller/ffffff SYSTEM - Unknown error during loading data from DB [Report number 6904B4D1-00000-000000]

...
time="2025-10-31T13:08:38Z" level=fatal msg="failed to run" err="exit status 199"
```

这表明 CRD 数据库已损坏。

## 获取错误报告

LINSTOR 控制器会在容器内的 `/var/log/linstor-controller/` 目录中生成一个包含详细堆栈跟踪的文件。
遗憾的是，容器重启后该文件会被立即清除，因此难以直接查看。
为了绕过这一限制，需要先停止 Piraeus operator 控制器，并修改 `linstor-controller` 容器的启动入口。

获取错误报告的步骤如下：

1.  停止 Piraeus operator 控制器（将其 Deployment 缩容为 0）。
2.  停止 `linstor-controller` Deployment（缩容为 0）。
3.  将 `linstor-controller` Deployment 的启动入口修改为运行 `sleep infinity`。
4.  移除探针（probe），避免容器被重启。
5.  等待容器启动后，`exec` 进入容器并手动启动控制器。
6.  待控制器崩溃后，读取错误报告。

```bash
kubectl scale deployment -n cozy-linstor piraeus-operator-controller-manager --replicas 0
kubectl scale deployment -n cozy-linstor linstor-controller --replicas 0
kubectl edit deploy -n cozy-linstor linstor-controller
```

此时会打开编辑器。
删除整个 `livenessProbe`、`readinessProbe` 和 `startupProbe` 部分。
找到 `linstor-controller` 容器部分（主容器），
将其中的 `args:` 替换为：
```yaml
command:
  - sleep
  - infinity
```
保存并退出后，将该 Deployment 扩容至 1 个副本并等待 Pod 启动：

```bash
kubectl scale deployment -n cozy-linstor linstor-controller --replicas 1
```

进入容器并手动启动控制器：
```bash
kubectl exec -ti -n cozy-linstor deploy/linstor-controller -- bash
```

```bash
root@linstor-controller-85fd6d6496-cdhbc:/# piraeus-entry.sh startController
```

你会看到包含报告编号的错误信息：
```
2025-10-31 13:19:46.765 [Main] ERROR LINSTOR/Controller/ffffff SYSTEM - Unknown error during loading data from DB [Report number 6904B76C-00000-000000]
```

现在读取错误报告：
```bash
root@linstor-controller-85fd6d6496-cdhbc:/# ls -l /var/log/linstor-controller/
root@linstor-controller-85fd6d6496-cdhbc:/# cat /var/log/linstor-controller/ErrorReport-6904B76C-00000-000000.log
```

错误报告示例：
```
ERROR REPORT 6904B76C-00000-000000

============================================================

Application:                        LINBIT? LINSTOR
Module:                             Controller
Version:                            1.31.3
Build ID:                           3734cb10b55e71a97b4c3004877e43641e820f9e
Build time:                         2025-07-10T06:00:07+00:00
Error time:                         2025-10-31 13:19:46
Node:                               linstor-controller-85fd6d6496-cdhbc
Thread:                             Main

============================================================

Reported error:
===============

Category:                           Error
Class name:                         ImplementationError
Class canonical name:               com.linbit.ImplementationError
Generated at:                       Method 'loadCoreObjects', Source file 'DatabaseLoader.java', Line #680

Error message:                      Unknown error during loading data from DB

Call backtrace:

    Method                                   Native Class:Line number
    loadCoreObjects                          N      com.linbit.linstor.dbdrivers.DatabaseLoader:680
    loadCoreObjects                          N      com.linbit.linstor.core.DbDataInitializer:169
    initialize                               N      com.linbit.linstor.core.DbDataInitializer:101
    startSystemServices                      N      com.linbit.linstor.core.ApplicationLifecycleManager:91
    start                                    N      com.linbit.linstor.core.Controller:379
    main                                     N      com.linbit.linstor.core.Controller:635

Caused by:
==========

Category:                           LinStorException
Class name:                         DatabaseException
Class canonical name:               com.linbit.linstor.dbdrivers.DatabaseException
Generated at:                       Method 'getInstance', Source file 'ObjectProtectionFactory.java', Line #89

Error message:                      ObjProt (/resources/GLD-CSXHK-006/PVC-91C1486F-CFE9-41E2-80E1-86477B187F2D) not found!

ErrorContext:


Call backtrace:

    Method                                   Native Class:Line number
    getInstance                              N      com.linbit.linstor.security.ObjectProtectionFactory:89
    getObjectProtection                      N      com.linbit.linstor.dbdrivers.AbsDatabaseDriver:288
    load                                     N      com.linbit.linstor.core.objects.ResourceDbDriver:173
    load                                     N      com.linbit.linstor.core.objects.ResourceDbDriver:47
    loadAll                                  N      com.linbit.linstor.dbdrivers.k8s.crd.K8sCrdEngine:237
    loadAll                                  N      com.linbit.linstor.dbdrivers.AbsDatabaseDriver:180
    loadCoreObjects                          N      com.linbit.linstor.dbdrivers.DatabaseLoader:444
    loadCoreObjects                          N      com.linbit.linstor.core.DbDataInitializer:169
    initialize                               N      com.linbit.linstor.core.DbDataInitializer:101
    startSystemServices                      N      com.linbit.linstor.core.ApplicationLifecycleManager:91
    start                                    N      com.linbit.linstor.core.Controller:379
    main                                     N      com.linbit.linstor.core.Controller:635


END OF ERROR REPORT.
```

你需要重点查找类似如下的错误信息：

```console
Error message: ObjProt (/resources/GLD-CSXHK-006/PVC-91C1486F-CFE9-41E2-80E1-86477B187F2D) not found!
```

或：

```console
Error message: Database entry of table LAYER_DRBD_VOLUMES could not be restored.
ErrorContext:   Details:     Primary key: LAYER_RESOURCE_ID = '4804', VLM_NR = '0'
```

这些信息会指明具体缺失或损坏的资源。


## 备份与分析

在进行任何修改之前，先保存所有 CR 以便分析和回滚：

```bash
kubectl get crds | grep -o ".*.internal.linstor.linbit.com" | \
  xargs kubectl get crds -ojson > crds.json

kubectl get crds | grep -o ".*.internal.linstor.linbit.com" | \
  xargs -I{} sh -xc "kubectl get {} -ojson > {}.json"

tar czvf backup-$(date +%d.%m.%Y).tgz *.json
```

由于 CR 的名称经过哈希处理而难以直接辨识，将它们全部导出为 JSON 并在工作站上使用顺手的工具检索会方便得多。


## 修复数据库

{{% alert color="warning" %}}
⚠️ 破坏性操作！

如果除删除外没有其他办法修复损坏的 CR，可以使用普通的 `kubectl delete` 删除有问题的 CR。请务必牢记：删除 CR 后，底层物理卷会作为孤儿卷留在存储节点上，不再受 LINSTOR 自动管理。如有需要，请稍后手动清理它们。
{{% /alert %}}

### 方法 1：使用辅助脚本

可以使用辅助脚本 `linstor-find-db.sh` 按不同条件查找对应资源：

```bash
#!/usr/bin/env bash
set -euo pipefail

layer_resource_id=""
vlm_nr=""
resource_name=""
node_name=""

for kv in "$@"; do
  k="${kv%%=*}"
  v="${kv#*=}"
  case "$k" in
    layer_resource_id) layer_resource_id="$v" ;;
    vlm_nr) vlm_nr="$v" ;;
    resource_name) resource_name="$v" ;;
    node_name) node_name="$v" ;;
    *) echo "Unknown key: $k" >&2; exit 2 ;;
  esac
done

shopt -s nullglob
files=(*.internal.linstor.linbit.com.json)
if ((${#files[@]}==0)); then
  echo "No *.internal.linstor.linbit.com.json files found" >&2
  exit 1
fi

if [[ -n "$layer_resource_id" && -n "$vlm_nr" ]]; then
  cat "${files[@]}" \
  | jq -r --arg lrid "$layer_resource_id" --arg vlnr "$vlm_nr" '
      .items[]?
      | select(.spec.layer_resource_id == ($lrid|tonumber) and .spec.vlm_nr == ($vlnr|tonumber))
      | "\(.kind).\(.apiVersion|split("/")[0])/\(.metadata.name)"
    '
  exit 0
fi

if [[ -n "$resource_name" && -n "$node_name" ]]; then
  cat "${files[@]}" \
  | jq -r --arg res "$resource_name" --arg node "$node_name" '
      .items[]?
      | select((.spec.resource_name|tostring|ascii_upcase) == ($res|tostring|ascii_upcase)
            and (.spec.node_name|tostring|ascii_upcase) == ($node|tostring|ascii_upcase))
      | "\(.kind).\(.apiVersion|split("/")[0])/\(.metadata.name)"
    '
  exit 0
fi

echo "Usage:
  $(basename "$0") layer_resource_id=NUM vlm_nr=NUM
  $(basename "$0") resource_name=NAME node_name=NAME" >&2
exit 2
```

将其保存为 `linstor-find-db.sh`，赋予可执行权限，并用它查找有问题的资源。

#### 示例 1：缺失 ObjProt

如果报错提示某个特定资源缺少 ObjProt：

```console
Error message: ObjProt (/resources/GLD-CSXHK-006/PVC-91C1486F-CFE9-41E2-80E1-86477B187F2D) not found!
```

查找该资源与节点对应的所有 CR：
```bash
chmod +x linstor-find-db.sh
./linstor-find-db.sh resource_name=PVC-91C1486F-CFE9-41E2-80E1-86477B187F2D node_name=GLD-CSXHK-006
```

示例输出：
```
LayerResourceIds.internal.linstor.linbit.com/b3e34e9fe5a79d4e8753d0ad4107d0af969d8faaefb88fbd68316950fa2a9242
LayerResourceIds.internal.linstor.linbit.com/dcbff8f66de95d7c6148b3fbb3a9934d226ffb6dfd405c8394ae5454dc87d348
Resources.internal.linstor.linbit.com/43319bec4ca2bbc21324663a9b716c3e4a7ba2607f0fa513dcc59172a1b37270
Volumes.internal.linstor.linbit.com/4ef559b8fe14b58647c99a76a2d3a11f9bbf2b413a448eaf3771777f673c0b4c
```

一次性删除它们：
```bash
kubectl delete $(./linstor-find-db.sh resource_name=PVC-91C1486F-CFE9-41E2-80E1-86477B187F2D node_name=GLD-CSXHK-006)
```

#### 示例 2：缺失 LayerDRBD 卷

如果报错提示缺少 LayerDRBD 卷：

```console
Error message: Database entry of table LAYER_DRBD_VOLUMES could not be restored.
ErrorContext:   Details:     Primary key: LAYER_RESOURCE_ID = '4804', VLM_NR = '0'
```

按 `layer_resource_id` 和 `vlm_nr` 查找资源：
```bash
./linstor-find-db.sh layer_resource_id=4804 vlm_nr=0
```

示例输出：
```
LayerStorageVolumes.internal.linstor.linbit.com/5b597f878f6bb586ddd7d7dc3bbddacbdabedf511861a411712440f66cc61a52
```

删除该资源：
```bash
kubectl delete $(./linstor-find-db.sh layer_resource_id=4804 vlm_nr=0)
```

### 迭代修复

删除有问题的资源后，再次在容器内尝试启动控制器：

```bash
piraeus-entry.sh startController
```

如果控制器再次崩溃，你会得到一份指向另一个资源的新错误报告。请重复以下流程：
1. 阅读错误报告以定位有问题的资源
2. 查找并删除该资源
3. 再次尝试启动控制器

持续迭代，直到控制器成功启动：

```console
2025-10-31 13:42:17.483 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Core objects load from database is in progress
2025-10-31 13:42:19.190 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Core objects load from database completed
...
2025-10-31 13:42:27.309 [Main] INFO  LINSTOR/Controller/ffffff SYSTEM - Controller initialized
```


## 重启控制器

修复基于 CR 的数据库后，需要将 `linstor-controller` Deployment 恢复至原始状态。
退出容器并删除修改过的 Deployment，以便 Piraeus operator 重新创建它：

```bash
kubectl delete deployment -n cozy-linstor linstor-controller
```

重新启用 Piraeus operator 控制器：

```bash
kubectl scale deployment -n cozy-linstor piraeus-operator-controller-manager --replicas 1
```

operator 会重新调谐 `linstor-controller` Deployment，并使用原始启动入口将其启动。

## 恢复到原始状态

如果操作过程中出现意外导致状态混乱，至少可以恢复到修复之前的状态：

```bash
# get saved files in another directory
mkdir restore; cd restore
tar xzf ../backup-*.tgz

# drop ALL CRs by CRD names, using json definitions for that (all CRs are removed when you delete CRD)
kubectl delete -f crds.json
# restore definitions (please notice `create` instead of usual `apply`
kubectl create -f crds.json

# restore all resources
kubectl get crds | grep -o ".*.internal.linstor.linbit.com" | xargs -I{} sh -xc "kubectl create -f {}.json"
```

完成后即可重新开始排查。
