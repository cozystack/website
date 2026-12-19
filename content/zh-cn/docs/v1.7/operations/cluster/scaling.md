---
title: 集群扩缩容：添加与移除节点
linkTitle: 集群扩缩容
description: 在 Cozystack 集群中添加和移除节点。
weight: 20
source_digest: sha256:2d828388e15c7501f9ce82e5e0296cd4d16a65db14fbfa3545315fb49d490982
l10n: mt
translation_review: auto-reviewed
---

## 向 Cozystack 集群添加节点

添加节点的方式与常规 Cozystack 安装类似。

1.  使用 Cozystack 定制构建的 Talos 镜像[在节点上安装 Talos](/docs/v1.7/install/talos/)。

1.  参考 [Talm](/docs/v1.7/install/kubernetes/talm/#3-generate-node-configuration-files)
    或 [talosctl](/docs/v1.7/install/kubernetes/talosctl/#2-generate-node-configuration-files) 指南，为新节点生成配置。

    例如，配置控制平面节点：

    ```bash
    talm template -e 192.168.123.20 -n 192.168.123.20 -t templates/controlplane.yaml -i > nodes/nodeN.yaml
    ```

    配置工作节点：
    ```bash
    talm template -e 192.168.123.20 -n 192.168.123.20 -t templates/worker.yaml -i > nodes/nodeN.yaml
    ```

1.  参考 [Talm](/docs/v1.7/install/kubernetes/talm/#41-apply-configuration-files)
    或 [talosctl](/docs/v1.7/install/kubernetes/talosctl/#3-apply-node-configuration) 指南，将生成的配置应用到节点。
    例如：

    ```bash
    talm apply -f nodes/nodeN.yaml -i
    ```

1.  等待节点重启并自动引导加入集群。
    你无需手动引导节点或在其上安装 Cozystack，所有步骤都会自动完成。

    可以运行 `kubectl get nodes` 检查结果。


## 从 Cozystack 集群移除节点

当集群节点发生故障时，Cozystack 会在其他节点上重新创建带复制的 PVC 和工作负载，自动保障高可用性。
但某些问题需要移除故障节点才能解决：

-   本地存储 PV 可能仍绑定在故障节点上，导致新 Pod 出现异常。
    这些卷需要手动清理。

-   故障节点仍存在于集群中，可能导致集群状态不一致并影响 Pod 调度。


### 第 1 步：从集群中移除节点

运行以下命令移除故障节点（将 `mynode` 替换为实际节点名）：

```bash
kubectl delete node mynode
```

如果故障节点是控制平面节点，还必须从 etcd 集群中移除对应的 etcd 成员：

```bash
talm -f nodes/node1.yaml etcd member list
```

示例输出：

```console
NODE         ID                  HOSTNAME   PEER URLS                    CLIENT URLS                  LEARNER
37.27.60.28  2ba6e48b8cf1a0c1    node1      https://192.168.100.11:2380  https://192.168.100.11:2379  false
37.27.60.28  b82e2194fb76ee42    node2      https://192.168.100.12:2380  https://192.168.100.12:2379  false
37.27.60.28  f24f4de3d01e5e88    node3      https://192.168.100.13:2380  https://192.168.100.13:2379  false
```

随后移除对应的成员（将 ID 替换为故障节点的成员 ID）：

```bash
talm -f nodes/node1.yaml etcd remove-member f24f4de3d01e5e88
```

### 第 2 步：移除绑定在故障节点上的 PVC 和 Pod

以下命令可帮助你清理故障节点上的残留资源：

-   **删除绑定在故障节点上的 PVC**：<br>
    （将 `mynode` 替换为故障节点的名称）

    ```bash
    kubectl get pv -o json | jq -r '.items[] | select(.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0] == "mynode").spec.claimRef | "kubectl delete pvc -n \(.namespace) \(.name)"' | sh -x
    ```

-   **删除所有命名空间中卡在 `Pending` 状态的 Pod**：

    ```bash
    kubectl get pod -A | awk '/Pending/ {print "kubectl delete pod -n " $1 " " $2}' | sh -x
    ```

### 第 3 步：检查资源状态

清理完成后，使用 `linstor advise` 检查是否存在任何资源问题：

```console
# linstor advise resource
╭───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────╮
┊ Resource                                 ┊ Issue                                             ┊ Possible fix                                                           ┊
╞═══════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════════╡
┊ pvc-02b0c0a1-e0b6-4e98-9384-60ff24f3b3b6 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-02b0c0a1-e0b6-4e98-9384-60ff24f3b3b6 ┊
┊ pvc-06e3b406-23f0-4f10-8b03-84063c1b2a12 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-06e3b406-23f0-4f10-8b03-84063c1b2a12 ┊
┊ pvc-a0b8aeaf-076e-4bd9-93ed-c4db09c04d0b ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-a0b8aeaf-076e-4bd9-93ed-c4db09c04d0b ┊
┊ pvc-a523ebeb-c3b6-468d-abe5-f6afbbf31081 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-a523ebeb-c3b6-468d-abe5-f6afbbf31081 ┊
┊ pvc-cf7e87b5-3e6d-4034-903d-4625830fb5b4 ┊ Resource expected to have 1 replicas, got only 0. ┊ linstor rd ap --place-count 1 pvc-cf7e87b5-3e6d-4034-903d-4625830fb5b4 ┊
┊ pvc-d344bc83-97fd-4489-bbe7-5399eea57165 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-d344bc83-97fd-4489-bbe7-5399eea57165 ┊
┊ pvc-d39345a9-5446-4c64-a5ba-957ff7c7a31f ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-d39345a9-5446-4c64-a5ba-957ff7c7a31f ┊
┊ pvc-db6d4236-93bd-4268-9dcc-0ed275b17067 ┊ Resource expected to have 1 replicas, got only 0. ┊ linstor rd ap --place-count 1 pvc-db6d4236-93bd-4268-9dcc-0ed275b17067 ┊
┊ pvc-ebb412c3-083c-4eee-93dc-70917ea6d87e ┊ Resource expected to have 1 replicas, got only 0. ┊ linstor rd ap --place-count 1 pvc-ebb412c3-083c-4eee-93dc-70917ea6d87e ┊
┊ pvc-f107aacb-78d7-4ac6-97f8-8ed529a9c292 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-f107aacb-78d7-4ac6-97f8-8ed529a9c292 ┊
┊ pvc-f347d71a-b646-45e5-a717-f0a745061beb ┊ Resource expected to have 1 replicas, got only 0. ┊ linstor rd ap --place-count 1 pvc-f347d71a-b646-45e5-a717-f0a745061beb ┊
┊ pvc-f6e96c83-6144-4510-b0ab-61936db52391 ┊ Resource expected to have 3 replicas, got only 2. ┊ linstor rd ap --place-count 3 pvc-f6e96c83-6144-4510-b0ab-61936db52391 ┊
╰───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────╯
```

运行 “Possible fix” 列中建议的 `linstor rd ap` 命令，以恢复预期的副本数。
