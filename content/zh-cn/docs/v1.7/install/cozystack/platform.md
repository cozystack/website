---
title: 将 Cozystack 作为平台安装
linkTitle: 作为平台安装
description: 将 Cozystack 作为开箱即用的平台进行安装，由系统自动管理所有组件。
weight: 10
source_digest: sha256:06ef1ca8e0fd77008bd0045e9d82983c5c82eb1ae2a1880d43333ad767db2685
l10n: mt
translation_review: auto-reviewed
---

部署 Cozystack 集群的**第三步**是在已在 Talos Linux 节点上安装并配置好的 Kubernetes 集群中安装 Cozystack。
此步骤的前置条件是已[安装 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。

如果你是第一次安装 Cozystack，建议先从 [Cozystack 教程](/docs/v1.7/getting-started/)入手。

如需规划生产就绪的部署，请按照以下指南操作。
本指南在结构上与教程保持一致，但提供了更详尽的细节并介绍了各种安装选项。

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

此操作会安装 Operator、CRD，并创建 `PackageSource` 资源。

### 在非 Talos 操作系统上安装

默认情况下，Cozystack Operator 配置为使用 Talos Linux 的 [KubePrism](https://www.talos.dev/{{< version-pin "talos_minor" >}}/kubernetes-guides/configuration/kubeprism/) 功能，该功能允许通过节点上的本地地址访问 Kubernetes API。

如果在 Talos Linux 以外的系统上安装 Cozystack，请在安装时设置 Operator 变体：

```bash
helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version X.Y.Z \
  --namespace cozy-system \
  --create-namespace \
  --set cozystackOperator.variant=generic \
  --set cozystack.apiServerHost=<YOUR_API_SERVER_IP> \
  --set cozystack.apiServerPort=6443
```

将 `<YOUR_API_SERVER_IP>` 替换为你的 Kubernetes API 服务器的内部 IP 地址（仅填写 IP，不含协议或端口）。

有关在通用 Kubernetes 发行版上部署 Cozystack 的完整指南，请参阅[在通用 Kubernetes 上部署 Cozystack](/docs/v1.7/install/kubernetes/generic/)。

## 2. 定义并应用平台 Package

Operator 运行起来后，下一步是定义并应用平台 Package。
平台 Package 是一个 `Package` 资源，用于定义 [Cozystack 变体](/docs/v1.7/operations/configuration/variants/)、[组件配置](/docs/v1.7/operations/configuration/components/)、关键网络配置、暴露的服务以及其他选项。

Cozystack 的配置在安装完成后仍可更新。
不过，如下所示的部分配置项在安装时为必填项。

以下是 **cozystack-platform.yaml** 的最小示例：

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

{{% alert color="info" %}}
Package 名称**必须**为 `cozystack.cozystack-platform`，以匹配安装程序创建的 PackageSource。
可通过 `kubectl get packagesource` 验证可用的 PackageSource。
{{% /alert %}}


### 2.1. 选择变体

Cozystack 的组件构成由变体定义。
`isp-full` 变体最为完整，覆盖从硬件层到托管应用层的所有层级。
若你在裸金属或虚拟机上部署 Cozystack 并希望发挥其全部能力，请选择此变体。

若你在已有 Kubernetes 集群上部署 Cozystack，或仅需部署不含附加服务的 Kubernetes 集群，请参阅[变体概览与对比](/docs/v1.7/operations/configuration/variants/)。

### 2.2. 微调组件

你可以添加可选组件或移除默认包含的组件。
详见[组件参考](/docs/v1.7/operations/configuration/components/)。

如果在云服务商的虚拟机或独立服务器上部署，通常需要禁用 MetalLB 并启用对应云服务商的负载均衡器，或采用其他网络配置。
请查阅[云服务商专用安装](/docs/v1.7/install/providers/)章节，其中可能已包含适用于你所用云服务商的完整生产集群部署指南。

### 2.3. 定义网络配置

将 `publishing.host` 和 `publishing.apiServerEndpoint` 中的 `example.org` 替换为你所控制的可路由完全限定域名（FQDN）。
如果仅有公网 IP 而没有可路由 FQDN，可使用短横线格式的 [nip.io](https://nip.io/)。

以下配置段提供了合理的默认值。
请检查这些值是否与你在前序步骤中使用的 Talos 节点配置一致。
如果使用 Talm 安装 Kubernetes，二者应当保持相同。

```yaml
networking:
  podCIDR: "10.244.0.0/16"
  podGateway: "10.244.0.1"
  serviceCIDR: "10.96.0.0/16"
  joinCIDR: "100.64.0.0/16"
```

{{% alert color="info" %}}
Cozystack 默认会收集匿名使用统计信息。要了解收集的数据内容以及如何退出，请参阅[遥测文档](/docs/v1.7/operations/configuration/telemetry/)。
{{% /alert %}}

### 2.4. 应用平台 Package

配置文件准备就绪后，应用它：

```bash
kubectl apply -f cozystack-platform.yaml
```

安装过程中，可以实时跟踪 Operator 日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator -f
```

等待片刻后，检查安装状态：

```bash
kubectl get hr -A
```

等待所有 release 进入 `Ready` 状态：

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

### 划分控制平面节点与工作节点

通常 Cozystack 至少需要三个工作节点来以高可用（HA）模式运行工作负载。Cozystack 组件默认未配置容忍度（toleration），因此不会调度到控制平面节点上。

不过，在测试场景中经常只有三个节点；或者你只有高配置硬件节点，希望同时运行控制平面和工作负载。这种情况下，需要移除节点上的控制平面污点（taint）。

移除节点控制平面污点的示例命令：

```bash
kubectl taint nodes --all node-role.kubernetes.io/control-plane-
```

## 3. 配置存储

Kubernetes 需要存储子系统为应用提供持久卷，但自身并不内置存储子系统。
Cozystack 提供 [LINSTOR](https://github.com/LINBIT/linstor-server) 作为存储子系统。

在接下来的步骤中，我们将访问 LINSTOR 接口、创建存储池并定义 StorageClass。


### 3.1. 检查存储设备

1.  设置访问 LINSTOR 的命令别名：

    ```bash
    alias linstor='kubectl exec -n cozy-linstor deploy/linstor-controller -- linstor'
    ```

1.  列出节点并检查就绪状态：

    ```bash
    linstor node list
    ```

    示例输出会显示节点名称和状态：

    ```console
    +-------------------------------------------------------+
    | Node | NodeType  | Addresses                 | State  |
    |=======================================================|
    | srv1 | SATELLITE | 192.168.100.11:3367 (SSL) | Online |
    | srv2 | SATELLITE | 192.168.100.12:3367 (SSL) | Online |
    | srv3 | SATELLITE | 192.168.100.13:3367 (SSL) | Online |
    +-------------------------------------------------------+
    ```

1.  列出可用的空闲存储设备：

    ```bash
    linstor physical-storage list
    ```

    示例输出会显示对应的节点名称：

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

1.  使用 ZFS 或 LVM 创建存储池。

    你也可以在节点重置后恢复先前创建的存储池。

    {{< tabs name="create_storage_pools" >}}
    {{% tab name="ZFS" %}}

```bash
linstor ps cdp zfs srv1 /dev/sdb --pool-name data --storage-pool data
linstor ps cdp zfs srv2 /dev/sdb --pool-name data --storage-pool data
linstor ps cdp zfs srv3 /dev/sdb --pool-name data --storage-pool data
```

[建议](https://github.com/LINBIT/linstor-server/issues/463#issuecomment-3401472020)为 ZFS 存储池设置 `failmode=continue`，以便由 DRBD 而非 ZFS 处理磁盘故障。

```bash
kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv1 -- zpool set failmode=continue data
kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv2 -- zpool set failmode=continue data
kubectl exec -ti -n cozy-linstor pod/linstor-satellite.srv3 -- zpool set failmode=continue data
```

    {{% /tab %}}
    {{% tab name="LVM" %}}

```bash
linstor ps cdp lvm srv1 /dev/sdb --pool-name data --storage-pool data
linstor ps cdp lvm srv2 /dev/sdb --pool-name data --storage-pool data
linstor ps cdp lvm srv3 /dev/sdb --pool-name data --storage-pool data
```

    {{% /tab %}}
    {{% tab name="节点重置后恢复 ZFS/LVM 存储池" %}}

```bash
for node in $(kubectl get nodes --no-headers -o custom-columns=":metadata.name"); do
  echo "linstor storage-pool create zfs $node data data"
done
# linstor storage-pool create zfs <node> data data
```

    {{% /tab %}}
    {{< /tabs >}}

1.  列出存储池以检查结果：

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


### 3.3. 创建 StorageClass

创建 StorageClass，并将其中一个设为默认存储类。


1.  创建包含 StorageClass 定义的文件。
    下面是一个合理的默认示例，提供 `local`（默认）和 `replicated` 两个存储类。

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

1.  应用 StorageClass 配置：

    ```bash
    kubectl apply -f storageclasses.yaml
    ```

1.  检查 StorageClass 是否已成功创建：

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

接下来配置 Cozystack 集群的访问方式。
根据你的基础设施情况，此步骤提供两种方案：

-   自有裸金属服务器或自托管虚拟机：选择 MetalLB 方案。
    MetalLB 是 Cozystack 默认的负载均衡器。
-   云服务商的虚拟机和独立服务器：选择节点公网 IP 方案。
    [大多数云服务商不支持 MetalLB](https://metallb.universe.tf/installation/clouds/)。

    请查阅[云服务商专用安装](/docs/v1.7/install/providers/)章节，其中可能已有针对你所用云服务商的生产集群部署说明。

### 4.a 配置 MetalLB

Cozystack 使用三类 IP 地址：

-   节点 IP：持久化且仅在集群内部有效。
-   虚拟浮动 IP：用于访问集群中的某个节点，仅在集群内部有效。
-   外部访问 IP：供 LoadBalancer 用于向集群外部暴露服务。

带有外部 IP 的服务可通过两种模式暴露：L2 模式和 BGP 模式。
L2 模式配置简单，但要求节点位于同一个二层（L2）广播域内，且负载均衡能力有限。
BGP 模式配置更复杂——需要准备可接收路由通告的 BGP 对等体——但能够实现真正的负载均衡，并在 IP 地址段选择上更加灵活。

为服务选择一段未使用的 IP 地址，此处使用 `192.168.100.200-192.168.100.250` 地址段。
如果使用 L2 模式，这些 IP 应与节点位于同一网段，或已配置所有必要的路由。

对于 BGP 模式，还需要 BGP 对等体 IP 地址以及本地和远端 AS 号。此处以 `192.168.20.254` 作为对等体 IP，分别以 `65000` 和 `65001` 作为本地和远端 AS 号。

创建并应用定义地址池的配置文件。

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
L2Advertisement 使用先前创建的 IPAddressPool 资源名称。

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

应用变更：

```bash
kubectl apply -f metallb-l2-advertisement.yml
```
{{% /tab %}}
{{% tab name="BGP 模式" %}}
首先，为**每个**对等体分别创建一个 BGPPeer 资源。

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

接着，创建一个 BGPAdvertisement 资源。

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
应用变更：

```bash
kubectl apply -f metallb-bgp-peer.yml
kubectl apply -f metallb-bgp-advertisement.yml
```
{{% /tab %}}
{{< /tabs >}}
<br/>

MetalLB 配置完成后，在 `tenant-root` 中启用 `ingress`：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '
{"spec":{
  "ingress": true
}}'
```

检查 HelmRelease `ingress` 和 `ingress-nginx-system` 以确认配置成功：

```bash
kubectl -n tenant-root get hr ingress ingress-nginx-system
```

正常输出示例：
```console
NAME                   AGE   READY   STATUS
ingress                47m   True    Helm upgrade succeeded for release tenant-root/ingress.v3 with chart ingress@1.8.0
ingress-nginx-system   47m   True    Helm upgrade succeeded for release tenant-root/ingress-nginx-system.v2 with chart cozy-ingress-nginx@0.35.1
```

接下来检查服务 `root-ingress-controller` 的状态：

```bash
kubectl -n tenant-root get svc root-ingress-controller
```

该 Service 应部署为 `TYPE: LoadBalancer`，并已分配正确的外部 IP：

```console
NAME                      TYPE           CLUSTER-IP      EXTERNAL-IP       PORT(S)          AGE
root-ingress-controller   LoadBalancer   10.96.91.83     192.168.100.200   80/TCP,443/TCP   48m
```

### 4.b. 配置节点公网 IP

如果云服务商不支持 MetalLB，可以通过节点的外部 IP 暴露 Ingress 控制器。

如果公网 IP 直接绑定在节点上，请直接指定这些公网 IP。
如果云服务商通过 1:1 NAT 提供公网 IP，则应使用**外部**网络接口的 IP 地址。

此处以 `192.168.100.11`、`192.168.100.12` 和 `192.168.100.13` 为例。

首先，为平台 Package 打补丁以指定要暴露的 IP：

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

接着，为根租户启用 `ingress`：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '{
  "spec":{
    "ingress": true
  }
}'
```

此后，即可通过指定的 IP 访问 Ingress。
按如下方式检查：

```bash
kubectl get svc -n tenant-root root-ingress-controller
```

该 Service 应部署为 `TYPE: ClusterIP`，并列出所有外部 IP：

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
  "ingress": true,
  "monitoring": true,
  "etcd": true
}}'
```

### 5.2. 检查集群状态与组件

检查已制备的持久卷：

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

现在可以获取 Ingress 控制器的公网 IP：

```bash
kubectl get svc -n tenant-root root-ingress-controller
```

示例输出：
```console
NAME                      TYPE           CLUSTER-IP     EXTERNAL-IP       PORT(S)                      AGE
root-ingress-controller   LoadBalancer   10.96.16.141   192.168.100.200   80:31632/TCP,443:30113/TCP   3m33s
```

### 5.3 访问 Cozystack 控制台

如果在平台 Package 的 `publishing.exposedServices` 中包含了 `dashboard`，Cozystack 控制台应当已经可用。

如果初始 Package 中未包含该项，请为平台 Package 打补丁：

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=json \
  -p '[{"op": "add", "path": "/spec/components/platform/values/publishing/exposedServices/-", "value": "dashboard"}]'
```

打开 `dashboard.example.org` 访问系统控制台，其中 `example.org` 为你在 `tenant-root` 中指定的域名。
页面将显示一个要求输入认证令牌的登录窗口。

获取 `tenant-root` 的认证令牌：

```bash
kubectl get secret -n tenant-root tenant-root -o go-template='{{ printf "%s\n" (index .data "token" | base64decode) }}'
```

使用该令牌登录。
现在你可以以管理员身份使用控制台。

后续你可以：

-   配置 OIDC，以替代令牌认证。
-   创建用户租户，并通过令牌或 OIDC 授予用户访问权限。

### 5.4 在 Grafana 中查看监控指标

通过 `grafana.example.org` 访问系统监控，其中 `example.org` 为你在 `tenant-root` 中指定的域名。
在本示例中，`grafana.example.org` 位于 192.168.100.200。

- 用户名：`admin`
- 获取密码：
  ```bash
  kubectl get secret -n tenant-root grafana-admin-password -o go-template='{{ printf "%s\n" (index .data "password" | base64decode) }}'
  ```


## 后续步骤

-   [配置 OIDC](/docs/v1.7/operations/oidc/)。
-   [创建用户租户](/docs/v1.7/getting-started/create-tenant/)。
