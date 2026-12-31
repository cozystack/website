---
title: 3. 安装并配置 Cozystack
linkTitle: 3. 安装 Cozystack
description: 安装 Cozystack、获取管理员访问权限、执行基础配置，并启用 UI 控制面板。
weight: 20
source_digest: sha256:a96f706d9dda8dabca5998cf7ec1c279af888b119dd31467642c1e92fba989db
l10n: mt
translation_review: auto-reviewed
---

## 目标

{{% alert color="info" %}}
本教程介绍如何将 Cozystack 作为**开箱即用的平台**进行安装。
如果你希望仅安装特定组件来构建自己的平台，
请参阅 [BYOP（构建你自己的平台）指南](/docs/v1.7/install/cozystack/kubernetes-distribution/)。
{{% /alert %}}

在本步骤中，我们将在[上一步准备好的 Kubernetes 集群](/docs/v1.7/getting-started/install-kubernetes/)上安装 Cozystack。

本教程将引导你完成以下阶段：

1.  安装 Cozystack Operator
1.  准备并应用 Cozystack 配置文件
1.  配置存储
1.  配置网络
1.  在根租户中部署 etcd、Ingress 和监控栈
1.  完成部署并访问 Cozystack 控制面板

## 1. 安装 Cozystack Operator

使用 OCI 镜像仓库中的 Helm chart 安装 Cozystack Operator。
该 Operator 负责管理所有 Cozystack 组件以及平台 Package 的生命周期。

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system \
  --create-namespace
```

将 `X.Y.Z` 替换为所需的 Cozystack 版本。
你可以在 [Cozystack 发布页面](https://github.com/cozystack/cozystack/releases) 查看可用版本。

{{% alert color="info" %}}
**如果因 `cozy-system` 已存在而导致安装中止。** 当 `cozy-system` 是先前中断的安装遗留下来的，
或者是为了本次安装而手动创建时，Helm 会拒绝接管并非由其创建的命名空间，
并输出 `invalid ownership metadata` 错误（或 `namespaces "cozy-system" already exists`，具体取决于 Helm 版本）。

如果该命名空间**并非**由其他工具（Terraform、Argo CD、其他 Helm release 等）管理，
可以加上 `--take-ownership` 标志重新运行命令（需要 Helm 3.17+），让 Helm 接管该命名空间：

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system \
  --create-namespace \
  --take-ownership
```

如果 `cozy-system` 由其他系统管理，请勿使用 `--take-ownership`——
否则 Helm 会静默成为新的所有者，后续升级或卸载 Cozystack release 时，
可能会违背原管理系统的意图，修改或删除该命名空间（以及该标志接管的其他任何资源）。
{{% /alert %}}

## 2. 准备并应用平台 Package

### 2.1. 准备配置文件

Operator 运行起来后，现在为其准备配置文件。
参考下方示例，将其保存为 **cozystack-platform.yaml**：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full
  components:
    platform:
      values:
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://api.example.org:443"
          exposedServices:
            - dashboard
            - api
        networking:
          podCIDR: "10.244.0.0/16"
          podGateway: "10.244.0.1"
          serviceCIDR: "10.96.0.0/16"
          joinCIDR: "100.64.0.0/16"
```

操作要点：

1.  将 `publishing.host` 和 `publishing.apiServerEndpoint` 中的 `example.org` 替换为你所控制的可路由完全限定域名（FQDN）。
    如果只有公网 IP 而没有 FQDN，可以使用带连字符格式（dash notation）的 [nip.io](https://nip.io/)。
2.  `networking.*` 各项的值必须与上一步使用 Talm 或 `talosctl` 引导 Kubernetes 集群时保持一致。
    示例中提供的设置是合理的默认值，大多数场景下均可直接使用。

本配置文件中的其他字段在本教程中无需修改。
不过，下面仍逐一说明各项含义：

-   `metadata.name` 必须为 `cozystack.cozystack-platform`，以匹配安装程序创建的 PackageSource。
-   `publishing.host` 用作 Cozystack 下创建的所有服务（如控制面板、Grafana、Keycloak 等）的主域名。
-   `publishing.apiServerEndpoint` 是 Cluster API 端点，用于为用户生成 kubeconfig 文件。建议使用可路由的 IP 地址而非本地地址。
-   `spec.variant: "isp-full"` 表示使用最完整的 Cozystack 组件集合。
    关于变体的更多信息，请参阅 [Cozystack 变体参考](/docs/v1.7/operations/configuration/variants/)。
-   `publishing.exposedServices` 列出要向用户开放的服务——此处为控制面板（UI）和 API。
-   `networking.*` 是底层 Kubernetes 集群的内部网络配置：
    -   `networking.podCIDR`——Kube-OVN 用于分配 Pod IP 的 CIDR 网段，不得与节点已有路由的任何网络重叠。
    -   `networking.podGateway`——Kube-OVN 为默认 Pod 子网分配的网关地址，使用 `podCIDR` 网段的 `.1` 地址（例如 `10.244.0.0/16` 对应 `10.244.0.1`）。
    -   `networking.serviceCIDR`——`ClusterIP` Service 的 CIDR 网段。该值**必须**与引导 Kubernetes 集群时使用的 `cluster.network.serviceSubnets` 一致：
        该配置在引导时即固化进 kube-apiserver，不重建集群无法更改，若此处不匹配将导致 DNS 和服务路由静默失效。
    -   `networking.joinCIDR`——Kube-OVN *join* 子网的 CIDR 网段，这是承载集群节点与 Pod 之间通信的内部网络。
        默认值 `100.64.0.0/16` 属于 [RFC 6598](https://datatracker.ietf.org/doc/html/rfc6598) 保留的共享地址空间（`100.64.0.0/10`），
        专用于此类纯内部通信。仅当它与节点已有路由的网络冲突时才需修改；
        关于该子网作用的背景说明，请参阅 [Kube-OVN join 子网参考](https://kubeovn.github.io/docs/stable/en/guide/subnet/#join-subnet)。

你可以在 [平台 Package 参考](/docs/v1.7/operations/configuration/platform-package/) 中进一步了解该配置文件。

{{% alert color="info" %}}
Cozystack 默认会收集匿名使用统计信息。要了解收集的数据内容及退出方式，请参阅 [遥测文档](/docs/v1.7/operations/configuration/telemetry/)。
{{% /alert %}}


### 2.2. 应用平台 Package

应用配置文件：

```bash
kubectl apply -f cozystack-platform.yaml
```

安装进行期间，你可以实时查看 Operator 日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator -f
```


### 2.3. 检查安装状态

稍等片刻，然后检查安装状态：

```bash
kubectl get hr -A
```

等待并反复检查，直到每一行都显示 `True`，类似如下示例：

```console
NAMESPACE                        NAME                        AGE    READY   STATUS
cozy-cert-manager                cert-manager                4m1s   True    Release reconciliation succeeded
cozy-cert-manager                cert-manager-issuers        4m1s   True    Release reconciliation succeeded
cozy-cilium                      cilium                      4m1s   True    Release reconciliation succeeded
cozy-cluster-api                 capi-operator               4m1s   True    Release reconciliation succeeded
cozy-cluster-api                 capi-providers              4m1s   True    Release reconciliation succeeded
cozy-dashboard                   dashboard                   4m1s   True    Release reconciliation succeeded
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

你实际安装的组件列表可能与上述示例有所不同，
具体取决于你的配置与 Cozystack 版本。

当所有组件均显示 `READY: True` 后，即可继续配置各个子系统。


## 3. 配置存储

Kubernetes 需要存储子系统来为应用提供持久卷，但本身并不自带该子系统。
Cozystack 提供 [LINSTOR](https://github.com/LINBIT/linstor-server) 作为存储子系统。

在接下来的步骤中，我们将访问 LINSTOR 接口、创建存储池并定义存储类。


### 3.1. 检查存储设备

1.  设置一个别名以便访问 LINSTOR：

    ```bash
    alias linstor='kubectl exec -n cozy-linstor deploy/linstor-controller -- linstor'
    ```

1.  列出节点并检查其就绪状态：

    ```bash
    linstor node list
    ```

    示例输出会展示节点名称及状态：

    ```console
    +-------------------------------------------------------+
    | Node | NodeType  | Addresses                 | State  |
    |=======================================================|
    | srv1 | SATELLITE | 192.168.100.11:3367 (SSL) | Online |
    | srv2 | SATELLITE | 192.168.100.12:3367 (SSL) | Online |
    | srv3 | SATELLITE | 192.168.100.13:3367 (SSL) | Online |
    +-------------------------------------------------------+
    ```

1.  列出可用的空闲设备：

    ```bash
    linstor physical-storage list
    ```

    示例输出会展示相同的节点名称：

    ```console
    +--------------------------------------------+
    | Size         | Rotational | Nodes          |
    |============================================|
    | 107374182400 | True       | srv3[/dev/sdb] |
    |              |            | srv1[/dev/sdb] |
    |              |            | srv2[/dev/sdb] |
    +--------------------------------------------+
    ```

### 3.2. 创建存储池

1.  使用 ZFS 创建存储池：

    ```bash
    linstor ps cdp zfs srv1 /dev/sdb --pool-name data --storage-pool data
    linstor ps cdp zfs srv2 /dev/sdb --pool-name data --storage-pool data
    linstor ps cdp zfs srv3 /dev/sdb --pool-name data --storage-pool data
    ```

    [建议](https://github.com/LINBIT/linstor-server/issues/463#issuecomment-3401472020)
    为 ZFS 存储池设置 `failmode=continue`，以便由 DRBD 而非 ZFS 来处理磁盘故障。

    ```bash
    kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv1 -- zpool set failmode=continue data
    kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv2 -- zpool set failmode=continue data
    kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv3 -- zpool set failmode=continue data
    ```

1.  列出存储池以检查创建结果：

    ```bash
    linstor sp l
    ```

    示例输出：

    ```console
    +-------------------------------------------------------------------------------------------------------------------------------------+
    | StoragePool          | Node | Driver   | PoolName | FreeCapacity | TotalCapacity | CanSnapshots | State | SharedName                |
    |=====================================================================================================================================|
    | DfltDisklessStorPool | srv1 | DISKLESS |          |              |               | False        | Ok    | srv1;DfltDisklessStorPool |
    | DfltDisklessStorPool | srv2 | DISKLESS |          |              |               | False        | Ok    | srv2;DfltDisklessStorPool |
    | DfltDisklessStorPool | srv3 | DISKLESS |          |              |               | False        | Ok    | srv3;DfltDisklessStorPool |
    | data                 | srv1 | ZFS      | data     |    96.41 GiB |     99.50 GiB | True         | Ok    | srv1;data                 |
    | data                 | srv2 | ZFS      | data     |    96.41 GiB |     99.50 GiB | True         | Ok    | srv2;data                 |
    | data                 | srv3 | ZFS      | data     |    96.41 GiB |     99.50 GiB | True         | Ok    | srv3;data                 |
    +-------------------------------------------------------------------------------------------------------------------------------------+
    ```

### 3.3. 创建存储类

最后，我们来创建两个存储类，并将其中一个设为默认存储类。


1.  创建一个包含存储类定义的文件。
    下方是一份合理的默认示例，定义了 `local`（默认）和 `replicated` 两个存储类。

    **storageclasses.yaml：**

    ```yaml
    ---
    apiVersion: storage.k8s.io/v1
    kind: StorageClass
    metadata:
      name: local
      annotations:
        storageclass.kubernetes.io/is-default-class: "true"
    provisioner: linstor.csi.linbit.com
    parameters:
      linstor.csi.linbit.com/storagePool: "data"
      linstor.csi.linbit.com/layerList: "storage"
      linstor.csi.linbit.com/allowRemoteVolumeAccess: "false"
    volumeBindingMode: WaitForFirstConsumer
    allowVolumeExpansion: true
    ---
    apiVersion: storage.k8s.io/v1
    kind: StorageClass
    metadata:
      name: replicated
    provisioner: linstor.csi.linbit.com
    parameters:
      linstor.csi.linbit.com/storagePool: "data"
      linstor.csi.linbit.com/autoPlace: "3"
      linstor.csi.linbit.com/layerList: "drbd storage"
      linstor.csi.linbit.com/allowRemoteVolumeAccess: "true"
      property.linstor.csi.linbit.com/DrbdOptions/auto-quorum: suspend-io
      property.linstor.csi.linbit.com/DrbdOptions/Resource/on-no-data-accessible: suspend-io
      property.linstor.csi.linbit.com/DrbdOptions/Resource/on-suspended-primary-outdated: force-secondary
      property.linstor.csi.linbit.com/DrbdOptions/Net/rr-conflict: retry-connect
    volumeBindingMode: Immediate
    allowVolumeExpansion: true
    ```

1.  应用存储类配置：

    ```bash
    kubectl apply -f storageclasses.yaml
    ```

1.  检查存储类是否创建成功：

    ```bash
    kubectl get storageclasses
    ```

    示例输出：

    ```console
    NAME              PROVISIONER              RECLAIMPOLICY   VOLUMEBINDINGMODE      ALLOWVOLUMEEXPANSION   AGE
    local (default)   linstor.csi.linbit.com   Delete          WaitForFirstConsumer   true                   11m
    replicated        linstor.csi.linbit.com   Delete          Immediate              true                   11m
    ```


## 4. 配置网络

接下来，配置 Cozystack 集群的访问方式。
根据你的基础设施情况，此步骤提供两种方案：

-   如果使用自有裸金属服务器或自建虚拟机，请选择 MetalLB 方案。
    MetalLB 是 Cozystack 的默认负载均衡器。
-   如果使用云服务商提供的虚拟机或独享服务器，请选择节点公网 IP 方案。
    [大多数云服务商不支持 MetalLB](https://metallb.universe.tf/installation/clouds/)。

    你也可以查看 [特定云服务商安装指南](/docs/v1.7/install/providers/) 章节，
    其中可能包含适用于你所用服务商的说明，可直接用于部署生产级集群。

### 4.a MetalLB 配置

Cozystack 使用三类 IP 地址：

-   节点 IP：固定不变，仅在集群内部有效。
-   虚拟浮动 IP：用于访问集群中的任意一个节点，仅在集群内部有效。
-   外部访问 IP：供 LoadBalancer 用于向集群外部暴露服务。

带有外部 IP 的服务可通过两种模式对外暴露：L2 和 BGP。
L2 模式配置简单，但要求节点位于同一个二层（L2）广播域内，且负载均衡能力有限。
BGP 模式配置相对复杂——需要有可接收路由通告的 BGP 对等体，但能够实现真正的负载均衡，并在选择 IP 地址段时提供更大灵活性。

为服务挑选一段未使用的 IP 地址，此处使用 `192.168.100.200-192.168.100.250`。
如果使用 L2 模式，这些 IP 要么与节点位于同一网段，要么已配置好通往它们的完整路由。

如果使用 BGP 模式，你还需要准备 BGP 对等体 IP 地址以及本地和远端 AS 号。此处我们以 `192.168.20.254` 作为对等体 IP，65000 和 65001 分别作为本地和远端 AS 号。

创建并应用用于描述地址池的文件。

**metallb-ip-address-pool.yml**
```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: cozystack
  namespace: cozy-metallb
spec:
  addresses:
    # used to expose services outside the cluster
    - 192.168.100.200-192.168.100.250
  autoAssign: true
  avoidBuggyIPs: false
```

```bash
kubectl apply -f metallb-ip-address-pool.yml
```

创建并应用 L2 或 BGP 通告所需的资源。

{{< tabs name="metallb_announce" >}}
{{% tab name="L2 模式" %}}
L2Advertisement 引用了我们此前创建的 IPAddressPool 资源名称。

**metallb-l2-advertisement.yml**
```yaml
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: cozystack
  namespace: cozy-metallb
spec:
  ipAddressPools:
    - cozystack
```
<br/>

应用更改：

```bash
kubectl apply -f metallb-l2-advertisement.yml
```
{{% /tab %}}
{{% tab name="BGP 模式" %}}
首先，为**每一个**对等体创建一个独立的 BGPPeer 资源。

**metallb-bgp-peer.yml**
```yaml
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata:
  name: peer1
  namespace: cozy-metallb
spec:
  myASN: 65000
  peerASN: 65001
  peerAddress: 192.168.20.254
```
<br/>

接下来，创建一个 BGPAdvertisement 资源。

**metallb-bgp-advertisement.yml**
```yaml
apiVersion: metallb.io/v1beta1
kind: BGPAdvertisement
metadata:
  name: cozystack
  namespace: cozy-metallb
spec:
  ipAddressPools:
  - cozystack
```
<br/>
应用更改：

```bash
kubectl apply -f metallb-bgp-peer.yml
kubectl apply -f metallb-bgp-advertisement.yml
```
{{% /tab %}}
{{< /tabs >}}
<br/>

完成 MetalLB 配置后，在 `tenant-root` 中启用 `ingress`：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '
{"spec":{
  "ingress": true
}}'
```

检查 `ingress` 和 `ingress-nginx-system` 这两个 HelmRelease，确认配置成功：

```bash
kubectl -n tenant-root get hr ingress ingress-nginx-system
```

正常输出示例：
```console
NAME                   AGE   READY   STATUS
ingress                47m   True    Helm upgrade succeeded for release tenant-root/ingress.v3 with chart ingress@1.8.0
ingress-nginx-system   47m   True    Helm upgrade succeeded for release tenant-root/ingress-nginx-system.v2 with chart cozy-ingress-nginx@0.35.1
```

接着检查 `root-ingress-controller` 服务的状态：

```bash
kubectl -n tenant-root get svc root-ingress-controller
```

该 Service 应以 `TYPE: LoadBalancer` 方式部署，并分配有正确的外部 IP：

```console
NAME                      TYPE           CLUSTER-IP      EXTERNAL-IP       PORT(S)          AGE
root-ingress-controller   LoadBalancer   10.96.91.83     192.168.100.200   80/TCP,443/TCP   48m
```

### 4.b. 节点公网 IP 配置

如果云服务商不支持 MetalLB，可以通过节点的外部 IP 来暴露 Ingress 控制器。

如果公网 IP 直接绑定在节点上，请直接填写这些 IP。
如果云服务商通过 1:1 NAT 提供公网 IP，请填写**外部**网络接口的 IP 地址。

此处我们使用 `192.168.100.11`、`192.168.100.12` 和 `192.168.100.13`。

首先，为平台 Package 打补丁以设置外部 IP：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge -p '{
  "spec": {
    "components": {
      "platform": {
        "values": {
          "publishing": {
            "externalIPs": [
              "192.168.100.11",
              "192.168.100.12",
              "192.168.100.13"
            ]
          }
        }
      }
    }
  }
}'
```

接下来，为根租户启用 `ingress`：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '{
  "spec":{
    "ingress": true
  }
}'
```

最后，在 Ingress 配置的 `externalIPs` 列表中添加这些外部 IP：

```bash
kubectl patch -n tenant-root ingresses.apps.cozystack.io ingress --type=merge -p '{
  "spec":{
    "externalIPs": [
      "192.168.100.11",
      "192.168.100.12",
      "192.168.100.13"
    ]
  }
}'
```

完成后，Ingress 即可通过指定的 IP 访问。
按如下方式进行验证：

```bash
kubectl get svc -n tenant-root root-ingress-controller
```

该 Service 应以 `TYPE: ClusterIP` 方式部署，并包含完整的外部 IP 列表：

```console
NAME                     TYPE       CLUSTER-IP   EXTERNAL-IP                                   PORT(S)         AGE
root-ingress-controller  ClusterIP  10.96.91.83  192.168.100.11,192.168.100.12,192.168.100.13  80/TCP,443/TCP  48m
```

## 5. 完成安装

### 5.1. 配置根 Tenant 服务

为根租户启用 `etcd` 和 `monitoring`：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '
{"spec":{
  "monitoring": true,
  "etcd": true
}}'
```

### 5.2. 检查集群状态与组件

检查已置备的持久卷：

```bash
kubectl get pvc -n tenant-root
```

示例输出：

```console
NAME                                     STATUS   VOLUME                                     CAPACITY   ACCESS MODES   STORAGECLASS   VOLUMEATTRIBUTESCLASS   AGE
data-etcd-0                              Bound    pvc-4cbd29cc-a29f-453d-b412-451647cd04bf   10Gi       RWO            local          <unset>                 2m10s
data-etcd-1                              Bound    pvc-1579f95a-a69d-4a26-bcc2-b15ccdbede0d   10Gi       RWO            local          <unset>                 115s
data-etcd-2                              Bound    pvc-907009e5-88bf-4d18-91e7-b56b0dbfb97e   10Gi       RWO            local          <unset>                 91s
grafana-db-1                             Bound    pvc-7b3f4e23-228a-46fd-b820-d033ef4679af   10Gi       RWO            local          <unset>                 2m41s
grafana-db-2                             Bound    pvc-ac9b72a4-f40e-47e8-ad24-f50d843b55e4   10Gi       RWO            local          <unset>                 113s
vmselect-cachedir-vmselect-longterm-0    Bound    pvc-622fa398-2104-459f-8744-565eee0a13f1   2Gi        RWO            local          <unset>                 2m21s
vmselect-cachedir-vmselect-longterm-1    Bound    pvc-fc9349f5-02b2-4e25-8bef-6cbc5cc6d690   2Gi        RWO            local          <unset>                 2m21s
vmselect-cachedir-vmselect-shortterm-0   Bound    pvc-7acc7ff6-6b9b-4676-bd1f-6867ea7165e2   2Gi        RWO            local          <unset>                 2m41s
vmselect-cachedir-vmselect-shortterm-1   Bound    pvc-e514f12b-f1f6-40ff-9838-a6bda3580eb7   2Gi        RWO            local          <unset>                 2m40s
vmstorage-db-vmstorage-longterm-0        Bound    pvc-e8ac7fc3-df0d-4692-aebf-9f66f72f9fef   10Gi       RWO            local          <unset>                 2m21s
vmstorage-db-vmstorage-longterm-1        Bound    pvc-68b5ceaf-3ed1-4e5a-9568-6b95911c7c3a   10Gi       RWO            local          <unset>                 2m21s
vmstorage-db-vmstorage-shortterm-0       Bound    pvc-cee3a2a4-5680-4880-bc2a-85c14dba9380   10Gi       RWO            local          <unset>                 2m41s
vmstorage-db-vmstorage-shortterm-1       Bound    pvc-d55c235d-cada-4c4a-8299-e5fc3f161789   10Gi       RWO            local          <unset>                 2m41s
```

检查所有 Pod 是否正常运行：

```bash
kubectl get pod -n tenant-root
```

示例输出：
```console
NAME                                           READY   STATUS    RESTARTS       AGE
etcd-0                                         1/1     Running   0              2m1s
etcd-1                                         1/1     Running   0              106s
etcd-2                                         1/1     Running   0              82s
grafana-db-1                                   1/1     Running   0              119s
grafana-db-2                                   1/1     Running   0              13s
grafana-deployment-74b5656d6-5dcvn             1/1     Running   0              90s
grafana-deployment-74b5656d6-q5589             1/1     Running   1 (105s ago)   111s
root-ingress-controller-6ccf55bc6d-pg79l       2/2     Running   0              2m27s
root-ingress-controller-6ccf55bc6d-xbs6x       2/2     Running   0              2m29s
root-ingress-defaultbackend-686bcbbd6c-5zbvp   1/1     Running   0              2m29s
vmalert-vmalert-644986d5c-7hvwk                2/2     Running   0              2m30s
vmalertmanager-alertmanager-0                  2/2     Running   0              2m32s
vmalertmanager-alertmanager-1                  2/2     Running   0              2m31s
vminsert-longterm-75789465f-hc6cz              1/1     Running   0              2m10s
vminsert-longterm-75789465f-m2v4t              1/1     Running   0              2m12s
vminsert-shortterm-78456f8fd9-wlwww            1/1     Running   0              2m29s
vminsert-shortterm-78456f8fd9-xg7cw            1/1     Running   0              2m28s
vmselect-longterm-0                            1/1     Running   0              2m12s
vmselect-longterm-1                            1/1     Running   0              2m12s
vmselect-shortterm-0                           1/1     Running   0              2m31s
vmselect-shortterm-1                           1/1     Running   0              2m30s
vmstorage-longterm-0                           1/1     Running   0              2m12s
vmstorage-longterm-1                           1/1     Running   0              2m12s
vmstorage-shortterm-0                          1/1     Running   0              2m32s
vmstorage-shortterm-1                          1/1     Running   0              2m31s
```

获取 Ingress 控制器的公网 IP：

```bash
kubectl get svc -n tenant-root root-ingress-controller
```

示例输出：

```console
NAME                      TYPE           CLUSTER-IP     EXTERNAL-IP       PORT(S)                      AGE
root-ingress-controller   LoadBalancer   10.96.16.141   192.168.100.200   80:31632/TCP,443:30113/TCP   3m33s
```

### 5.3 访问 Cozystack 控制面板

如果你在第 2 步中已在平台 Package 的 `publishing.exposedServices` 列表中包含 `dashboard`，那么 Cozystack 控制面板已经可用。

如果初始配置中未包含它，请为平台 Package 打补丁：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/publishing/exposedServices/-", "value": "dashboard"}]'
```

打开 `dashboard.example.org` 访问系统控制面板（其中 `example.org` 是你为 `tenant-root` 指定的域名）。
你将看到一个需要输入认证令牌的登录窗口。

获取 `tenant-root` 的认证令牌：

```bash
kubectl get secret -n tenant-root tenant-root -o go-template='{{ printf "%s\n" (index .data "token" | base64decode) }}'
```

使用该令牌登录，
现在你就可以以管理员身份使用控制面板了。

接下来，你可以进一步：

-   配置 OIDC，以 OIDC 认证替代令牌登录。
-   创建用户租户，并通过令牌或 OIDC 为用户授予访问权限。

### 5.4 在 Grafana 中查看监控指标

通过 `grafana.example.org` 访问系统监控（其中 `example.org` 是你为 `tenant-root` 指定的域名）。
在本示例中，`grafana.example.org` 解析至 192.168.100.200。

-   用户名：`admin`
-   获取密码：

    ```bash
    kubectl get secret -n tenant-root grafana-admin-password -o go-template='{{ printf "%s\n" (index .data "password" | base64decode) }}'
    ```

## 下一步

继续 Cozystack 教程，[创建用户租户](/docs/v1.7/getting-started/create-tenant/)。
