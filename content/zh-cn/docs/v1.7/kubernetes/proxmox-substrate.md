---
title: 在 Proxmox VE 上运行租户 Kubernetes 工作节点
linkTitle: Proxmox VE 底层架构
description: 通过 Cluster API Proxmox 提供程序、Proxmox cloud-controller-manager 和 Proxmox CSI 驱动，在外部 Proxmox VE 集群而非 KubeVirt 上运行托管 Kubernetes 集群的工作节点。
weight: 70
source_digest: sha256:db1f81f91e161273dadc4a692f47890b7d24b66cbef8ccdb5e00ee6cfcc48101
l10n: mt
translation_review: auto-reviewed
---

{{< note >}}
截至 Cozystack v1.7，Proxmox VE 底层架构为**可选启用且处于实验阶段**的功能。
它已随平台发布，由维护者在 Proxmox VE 9.2 上完成测试，但尚未纳入项目的发布门禁。
支持级别的相关决策可在 [cozystack/cozystack#3481](https://github.com/cozystack/cozystack/issues/3481) 中追踪。
{{< /note >}}

## 简介

默认情况下，Cozystack 中的托管（租户）Kubernetes 集群的控制平面由 Kamaji 在管理集群中运行，而其工作节点作为 KubeVirt 虚拟机运行在同一集群内。

使用 `substrate: proxmox` 时，控制平面保持原位不动，而**工作节点会通过 Cluster API provider for Proxmox（capmox）在外部 Proxmox VE 集群上克隆为虚拟机**。工作节点路径无需嵌套虚拟化，也无需 KubeVirt。

```
Management cluster (Cozystack)                 Proxmox VE cluster
┌──────────────────────────────────┐           ┌─────────────────────────┐
│ Kamaji control plane (tenant A)  │◄── join ──│ worker VM  (pool: a)    │
│ capmox + in-cluster IPAM         │── clone ─►│ worker VM  (pool: a)    │
│ proxmox-ccm   (tenant ns)        │── API ───►│ worker VM  (pool: b)    │
│ proxmox-csi controller (tenant ns)│── API ──►│ Talos VM template       │
└──────────────────────────────────┘           └─────────────────────────┘
```

| 组件 | 运行位置 | 功能 |
|---|---|---|
| capmox（`ProxmoxCluster`、`ProxmoxMachineTemplate`） | 管理集群，`cozy-cluster-api` | 从 Talos 模板克隆工作节点虚拟机，并从集群内 IPAM 池分配静态 IP |
| Proxmox cloud-controller-manager | 管理集群，租户命名空间 | 通过租户的管理员 kubeconfig 设置 `providerID` 和区域/可用区标签，并清除租户 Node 上的 `uninitialized` 污点 |
| Proxmox CSI 控制器 | 管理集群，租户命名空间 | 为租户 PersistentVolume 创建并挂载 Proxmox 磁盘 |
| Proxmox CSI 节点插件 | 租户集群 | 挂载磁盘；不携带任何虚拟化管理程序凭据 |

虚拟化管理程序令牌永远不会进入租户集群。

## 支持矩阵

| | 已验证 | 备注 |
|---|---|---|
| Cozystack | v1.7.0-rc.1 和 `main` | v1.6 不包含此底层架构 |
| Proxmox VE | 9.2.x | 8.x 未测试；所用 API 调用自 8.x 起均已存在 |
| capmox | v0.7.7（内置） | |
| Talos | `kubernetes-nodes` 中 `talos.version` 对应的版本 | 模板必须与之匹配 |
| 工作节点存储 | ZFS 存储池（已验证链接克隆） | 任何支持克隆的存储均应可用；LVM-thin 未测试 |
| PV 存储 | 任意包含 `images` 内容的 Proxmox 存储 | 建议每个租户独立使用一个存储，参见*隔离* |
| 网络 | 挂载在 Proxmox 网桥上的虚拟机网卡，可选 VLAN 标签 | 工作节点必须能够访问租户 apiserver 的 LoadBalancer IP |

## 前置条件

在 **Proxmox VE** 侧：

- 管理集群能够访问的 API 端点 `https://<pve-host>:8006`；
- 供工作节点接入的网桥，需与管理集群的 LoadBalancer 网段三层互通（在该底层架构下，租户 apiserver 通过 `LoadBalancer` Service 暴露）；
- 该二层网络上一段空闲的静态 IPv4 地址范围，供工作节点使用，且不得与任何 DHCP 地址池重叠；
- 存放 Talos 模板的存储（工作节点默认作为其链接克隆创建）；
- 工作节点可访问的 DNS 解析器（无法使用管理集群的 CoreDNS）。

在 **Cozystack** 侧：

- 运行正常的管理集群，已安装 `iaas` 软件包组合；
- MetalLB / LoadBalancer 地址池，因为每个租户 apiserver 都需要一个独立地址。

## 1. 启用软件包

将 Proxmox 基础设施提供程序添加到平台已启用的软件包列表中。
集群内 IPAM 提供程序会作为其依赖项自动引入。

```yaml
# spec.components.platform.values of the cozystack.cozystack-platform Package
bundles:
  enabledPackages:
    - cozystack.capi-provider-infra-proxmox
```

在部署该提供程序之前，先创建其认证所需的 Secret。
capi-operator 会首先获取该 Secret；如果缺失，则不会进行安装，且 `InfrastructureProvider` 会报告获取失败。

```bash
kubectl -n cozy-cluster-api create secret generic capmox-config \
  --from-literal=PROXMOX_URL='https://pve.example.com:8006' \
  --from-literal=PROXMOX_TOKEN='capmox@pve!cozystack' \
  --from-literal=PROXMOX_SECRET='<token secret>'
```

三个容易出错的细节：

- `PROXMOX_URL` 仅填写基础地址 `https://host:8006`；capmox 会自行追加 `/api2/json`。
- `PROXMOX_TOKEN` 为完整标识 `user@realm!tokenid`，而非单独的令牌 ID。
- 轮换令牌后，需要重启 capmox manager Pod 才会生效。

检查状态：

```bash
kubectl -n cozy-cluster-api get infrastructureproviders,ipamproviders
kubectl -n cozy-cluster-api get deploy | grep -E 'capmox|ipam'
```

## 2. 准备 Proxmox：用户、令牌与资源池

为平台创建用户和令牌。使用**权限分离令牌（privilege-separated tokens）**，并同时向所属用户授予相应权限：Proxmox 会将令牌权限上限约束为其所属用户的权限。

对于 capmox 本身，请遵循该提供程序的[使用指南](https://github.com/ionos-cloud/cluster-api-provider-proxmox/blob/main/docs/Usage.md)：

```bash
pveum user add capmox@pve
pveum aclmod / -user capmox@pve -role PVEVMAdmin
pveum user token add capmox@pve cozystack -privsep 0
```

在 `/` 上授予 `PVEVMAdmin` 是提供程序文档推荐的做法；更精细的权限集合参见其高级配置文档。该令牌为平台级共享：capmox 使用它为所有租户克隆工作节点（参见*隔离*）。

为每个**租户**创建一个资源池和专用存储，并仅在对应路径上授予租户 CCM 和 CSI 令牌所需权限：

| 组件 | 权限 | 路径 |
|---|---|---|
| CSI 控制器 | `VM.Audit`、`VM.Config.Disk` | `/pool/<tenant-pool>` |
| CSI 控制器 | `Datastore.Allocate`、`Datastore.AllocateSpace`、`Datastore.Audit` | `/storage/<tenant-storage>` |
| CCM | `VM.Audit`、`VM.GuestAgent.Audit` | `/pool/<tenant-pool>` |
| CCM | `Sys.Audit` | `/` |

```bash
pveum pool add tenant-a
pveum user add tenant-a@pve
pveum user token add tenant-a@pve csi --privsep 1
pveum user token add tenant-a@pve ccm --privsep 1
pveum role add CozyCSI -privs "VM.Audit VM.Config.Disk"
pveum role add CozyCSIStorage -privs "Datastore.Allocate Datastore.AllocateSpace Datastore.Audit"
pveum role add CozyCCM -privs "VM.Audit VM.GuestAgent.Audit"
# the user ...
pveum acl modify /pool/tenant-a          --users tenant-a@pve --roles CozyCSI,CozyCCM
pveum acl modify /storage/tenant-a-disks --users tenant-a@pve --roles CozyCSIStorage
pveum acl modify /                       --users tenant-a@pve --roles PVEAuditor
# ... and each token, which Proxmox caps at the user's permissions
pveum acl modify /pool/tenant-a          --tokens 'tenant-a@pve!csi' --roles CozyCSI
pveum acl modify /storage/tenant-a-disks --tokens 'tenant-a@pve!csi' --roles CozyCSIStorage
pveum acl modify /pool/tenant-a          --tokens 'tenant-a@pve!ccm' --roles CozyCCM
pveum acl modify /                       --tokens 'tenant-a@pve!ccm' --roles PVEAuditor
pveum user token permissions tenant-a@pve csi --path /pool/tenant-a
```

为什么使用资源池：capmox 会将它克隆出的每台工作节点虚拟机（包括替换节点）加入 `proxmox.pool`，因此 `/pool/<name>` 上的 ACL 会自动覆盖租户的所有虚拟机，无需重复授权。

## 3. 构建 Talos 虚拟机模板

工作节点从虚拟化管理程序上预先存在的 Talos 虚拟机模板克隆而来。请使用仓库自带的脚本构建该模板；脚本会从 `kubernetes-nodes` Chart 中读取 `talos.version` 和 `talos.schematicID`，以确保模板与 Chart 渲染出的机器配置完全一致。

```bash
# prints the program it would run, for review
hack/proxmox-talos-template.sh print 9000 local-zfs

# creates the template over ssh on the PVE node
COZY_PVE_SSH=root@pve.example.com hack/proxmox-talos-template.sh create 9000 local-zfs
```

脚本会打印需填入 `proxmox.templateTags` 的标签。切**勿**使用平台发布的 `nocloud-amd64.raw.xz` 构建模板：那是裸金属节点镜像，其中的 `zfs` 扩展会阻止虚拟机完成启动，导致每隔约 70 分钟重启一次。

## 4. 创建租户集群

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: px
  namespace: tenant-a
spec:
  substrate: proxmox
  proxmox:
    allowedNodes: ["pve1", "pve2"]        # empty = every node
    dnsServers: ["10.0.0.1"]
    insecure: true                        # stock PVE serves a self-signed cert
    ipv4Config:
      addresses: ["10.0.0.120-10.0.0.170"]
      gateway: "10.0.0.1"
      prefix: 24
    ccm:
      credentialsSecretName: proxmox-ccm   # keys: url, token_id, token_secret, region
    csi:
      enabled: true
      credentialsSecretName: proxmox-csi
      storageClasses:
        - name: proxmox
          storage: tenant-a-disks
          fstype: ext4
          reclaimPolicy: Delete
  # ... the rest of the usual Kubernetes spec
```

这两个凭据 Secret 位于**管理集群的租户命名空间**中，包含 `url`、`token_id`、`token_secret` 和 `region` 键（`region` 是 Proxmox 集群的名称，控制器会将其作为 `topology.kubernetes.io/region` 标记在 Node 上。注意这里的 URL 包含 `/api2/json`，与 capmox 的 `PROXMOX_URL` 不同）：

```bash
kubectl -n tenant-a create secret generic proxmox-csi \
  --from-literal=url='https://pve.example.com:8006/api2/json' \
  --from-literal=token_id='tenant-a@pve!csi' \
  --from-literal=token_secret='<secret>' \
  --from-literal=region='pve'
```

`substrate` 不可变：拒绝在已有集群上切换底层架构，请创建新集群。

## 5. 添加工作节点池

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: KubernetesNodes
metadata:
  name: px-md0
  namespace: tenant-a
spec:
  cluster: px
  substrate: proxmox
  minReplicas: 2
  maxReplicas: 2
  resources:
    cpu: 4
    memory: 8Gi
  proxmox:
    templateTags: ["cozystack", "talos", "talos-v1.13.6", "schematic-ce4c9805"]
    full: false                 # linked clone (default)
    network:
      bridge: vmbr0
      vlan: 60                  # optional
    pool: tenant-a
    dnsServers: ["10.0.0.1"]
```

`templateTags` 必须与模板的标签集合**完全相等**，而不能只是子集：哪怕缺少一个标签也会报错 `found 0 VM templates with tags ...`，即使模板上明显带有这些标签。

`resources.cpu` / `memory` 会转换为 capmox 的 `numCores` / `memoryMiB`（向上取整）。

## 6. 验证

```bash
# management cluster
kubectl -n tenant-a get cluster,proxmoxcluster,machinedeployment,machine
kubectl -n tenant-a get proxmoxmachines -o custom-columns='NAME:.metadata.name,VMID:.spec.virtualMachineID,NODE:.status.proxmoxNode,IP:.status.ipAddresses.net0.ipv4,STATE:.status.vmStatus'
kubectl -n tenant-a get inclusterippools,ipaddresses.ipam.cluster.x-k8s.io
kubectl -n tenant-a get deploy kubernetes-px-pccm kubernetes-px-pcsi-controller

# tenant cluster
kubectl --kubeconfig <tenant kubeconfig> get nodes -o wide
kubectl --kubeconfig <tenant kubeconfig> get nodes -o custom-columns='NODE:.metadata.name,PROVIDER-ID:.spec.providerID,TAINTS:.spec.taints[*].key'
kubectl --kubeconfig <tenant kubeconfig> -n csi-proxmox get pods
```

健康的节点与对应的 CAPI `Machine` 具有相同的 `providerID`（`proxmox://<SMBIOS UUID>`，为此 CCM 以 `capmox` 模式运行），带有 `topology.kubernetes.io/region|zone` 标签，且不存在 `node.cloudprovider.kubernetes.io/uninitialized` 污点。

该集成涵盖并已在 PVE 9.2 上实地验证的功能包括：
PVC 创建 → 挂载 → 在线扩容 → 删除；通过节点池实现 Cluster Autoscaler 扩容与缩容；工作节点滚动替换；MachineHealthCheck。

## 隔离：设计能提供什么与不能提供什么

- 虚拟化管理程序令牌仅组合注入到管理集群中的 CCM 和 CSI 控制器中，不会复制到租户集群。
- 租户是其自身集群的 cluster-admin，而控制器会按租户对象的声明执行操作：CSI 控制器会将 PV 指定的磁盘挂载到 Node 指定的虚拟机上。**权限范围由 Proxmox ACL 保证**，而非控制器本身：即每个租户一个资源池和一个独立存储。
- 在多个租户之间共享的存储无法限制权限范围：其上的 `Datastore.Allocate` 权限可以访问该存储上的所有卷。
- capmox 本身（创建虚拟机）目前对所有租户共用一个平台级令牌；上游正在开发 `ProxmoxCluster` 上的按租户 `credentialsRef` 支持。

## 限制（v1.7）

- 可选启用且处于实验阶段，尚无发布门禁（上游存在 e2e 测试通道，但其夜间运行为可选且当前跳过）。
- 仅支持工作节点。Cozystack 的 `vm-disk` / `vm-instance` 应用仍在 KubeVirt 上运行，面向它们的 Proxmox 底层架构尚在设计中。
- 租户（Tenant）`Kubernetes` 资源类型作为 KubeVirt 变体的一部分发布，因此即使所有节点池都运行在 Proxmox 上，管理集群仍需安装 KubeVirt 软件包。
- 不支持 DHCP：capmox 仅从 `ipv4Config` 分配静态地址。
- 链接克隆会持续引用模板的基础快照；轮换模板时需使用新标签创建新的 VMID 并滚动更新节点池。
- 不支持在线迁移感知：CCM 会将看不见的虚拟机判定为已销毁，并删除对应的 Node。
- Cozystack 的 Terraform provider 尚未对 `substrate`/`proxmox.*` 建模；在此类集群上运行 `terraform apply` 会将其覆盖。

## 故障排查

| 现象 | 原因 | 解决方法 |
|---|---|---|
| `InfrastructureProvider` 未安装，出现获取错误 | `capmox-config` Secret 缺失或位于错误的命名空间 | 在 `cozy-cluster-api` 中创建该 Secret |
| 每次 API 调用都返回 501 | `PROXMOX_URL` 已包含 `/api2/json` | 改用基础地址 `https://host:8006` |
| `found 0 VM templates with tags ...` | `templateTags` ≠ 模板的标签集合 | 精确列出模板上的所有标签 |
| Machine 状态为 `VMProvisioned=True`，节点始终未加入，无 CSR | 工作节点无法访问租户 apiserver 的 LoadBalancer IP，或 `dnsServers` 不可达 | 修复三层网络连通性或 DNS 配置 |
| Node 状态为 `Ready` 但保留 `uninitialized` 污点，节点池一直处于 `ScalingUp` | CCM 未运行或处于崩溃重启循环 | 执行 `kubectl -n <tenant ns> logs deploy/kubernetes-<cluster>-pccm` |
| CSI 节点插件处于 `CrashLoopBackOff`，报错 `Failed to get region or zone` | CCM 尚未为节点打上标签 | 等待 CCM 完成标记 |
| 虚拟机每隔约 70 分钟重启，始终无法加入 | 使用了裸金属 `nocloud` 镜像构建模板 | 使用 `hack/proxmox-talos-template.sh` 重新构建模板 |
| `TalosConfigTemplate.Spec is immutable` | 已有集群的 apiserver 地址发生了变更 | 删除该模板，reconcile Job 会重新创建 |
| capmox 卡在 `Waiting for Cluster Controller to set OwnerRef` | `ProxmoxCluster` 上存在 `cluster.x-k8s.io/managed-by` 注解 | 非 Chart 预期行为，请提交问题反馈 |

## 参见

- [托管 Kubernetes](/docs/v1.7/kubernetes/)——本页面所扩展的应用文档
- Cluster API provider for Proxmox：https://github.com/ionos-cloud/cluster-api-provider-proxmox
- Proxmox CCM / CSI：https://github.com/sergelogvinov/proxmox-cloud-controller-manager、https://github.com/sergelogvinov/proxmox-csi-plugin
- 支持级别提案：https://github.com/cozystack/community/pull/98
