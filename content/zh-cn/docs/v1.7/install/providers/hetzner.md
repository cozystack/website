---
title: 如何在 Hetzner 上安装 Cozystack
linkTitle: Hetzner.com
description: 如何在 Hetzner 上安装 Cozystack
weight: 30
aliases:
- /docs/v1.7/operations/talos/installation/hetzner
- /docs/v1.7/talos/installation/hetzner
- /docs/v1.7/talos/install/hetzner
source_digest: sha256:fac209ada2d4733cf1d1a00a98919aea22a80de1a64b7d97579a57b38821fec2
l10n: mt
translation_review: auto-reviewed
---

本指南将帮助你在 [Hetzner](https://www.hetzner.com/) 提供的专用服务器上安装 Cozystack。
整个过程包含多个步骤，涵盖基础设施准备、安装 Talos Linux、配置 cloud-init 以及引导集群。


## 准备基础设施和网络

在 Hetzner 上安装需满足通用的[硬件要求](/docs/v1.7/install/hardware-requirements/)，并包含若干额外要求。

### 网络选项

集群中各 Cozystack 节点之间的网络连接有两种方案：

-   **使用 vSwitch 创建子网。**
    推荐在生产环境中使用此方案。

    采用此方案时，专用服务器必须部署在 [Hetzner robot](https://robot.hetzner.com/) 上。
    此外，Hetzner 要求使用其自身的负载均衡器 RobotLB 来替代 Cozystack 默认的 MetalLB。
    Cozystack 自 v0.35.0 版本起已将 RobotLB 作为可选组件内置。
    
-   **仅使用专用服务器的公网 IP。**
    此方案适用于概念验证（PoC）安装，但不推荐用于生产环境。


### 使用 vSwitch 配置子网

完成以下步骤，为安装 Cozystack 做好服务器准备：

1.  在 Hetzner 中进行网络配置（仅适用于 **vSwitch 子网**方案）。

    按照 RobotLB README 中的[前置条件部分](https://github.com/Intreecom/robotlb/blob/master/README.md#prerequisites)完成操作：

    1.  创建一个 [vSwitch](https://docs.hetzner.com/cloud/networks/connect-dedi-vswitch/)。
    2.  使用它为 Hetzner 上的专用服务器分配 IP。
    3.  创建一个子网以[连接你的专用服务器](https://docs.hetzner.com/cloud/networks/connect-dedi-vswitch/)。

    注意，无需手动部署 RobotLB。
    你将在本指南的“安装 Cozystack”步骤中配置 Cozystack，将其作为可选组件自动安装。

### 禁用安全启动（Secure Boot）

1.  确保已禁用安全启动（Secure Boot）。

    本指南采用的 Talos 安装流程（在救援模式下通过 `installimage` 写入标准 EFI/MBR 布局）要求禁用安全启动。Talos 确实通过 UKI / SecureBoot 安装流程支持 UEFI 安全启动，但本文不涵盖该方式。
    如果服务器配置了安全启动，请在继续之前于 BIOS 中将其禁用——否则在安装 Talos 后服务器将无法启动。

    使用以下命令检查状态：

    ```console
    # mokutil --sb-state
    SecureBoot disabled
    Platform is in Setup Mode
    ```

在本指南的其余部分，假设采用以下网络配置：

- Hetzner 云网络为 `10.0.0.0/16`，名称为 `network-1`。
- 包含专用服务器的 vSwitch 子网为 `10.0.1.0/24`。
- vSwitch VLAN ID 为 `4000`。

- 共有三台专用服务器，其公网和私网 IP 如下：
  - `node1`，公网 IP `12.34.56.101`，vSwitch 子网 IP `10.0.1.101`
  - `node2`，公网 IP `12.34.56.102`，vSwitch 子网 IP `10.0.1.102`
  - `node3`，公网 IP `12.34.56.103`，vSwitch 子网 IP `10.0.1.103`

## 1. 安装 Talos Linux

部署 Cozystack 的第一阶段是在专用服务器上安装 Talos Linux。

Talos 是一款专为以最安全、最高效的方式运行 Kubernetes 而设计的 Linux 发行版。
要了解 Cozystack 为何选择 Talos 作为集群基础，
请阅读[Cozystack 中的 Talos Linux](/docs/v1.7/guides/talos/)。

### 1.1 在救援模式下安装 boot-to-talos

我们将使用 [`boot-to-talos`](https://github.com/cozystack/boot-to-talos) 工具，从 Hetzner 救援系统引导进入 Talos。
随后在应用 Talm 配置时，Talos 将被安装到磁盘上。
请在每台专用服务器上执行以下步骤。

1.  将服务器切换至救援模式，并通过 SSH 登录服务器。

1.  确认稍后用于安装 Talos 的磁盘（例如 `/dev/nvme0n1`）。

1.  下载并安装 `boot-to-talos`：

    ```bash
    curl -sSL https://github.com/cozystack/boot-to-talos/raw/refs/heads/main/hack/install.sh | sh -s
    ```

    安装完成后，`boot-to-talos` 二进制文件应在你的 `PATH` 中可用：

    ```bash
    boot-to-talos -h
    ```

### 1.2. 使用 boot-to-talos 安装 Talos Linux

1.  启动安装程序：

    ```bash
    boot-to-talos
    ```

    根据提示输入：

    -   选择模式 `1. boot`。
    -   确认或更改 Talos 安装镜像。
        默认值指向 Cozystack Talos 镜像（默认的 Cozystack 镜像即可适用）。
    -   提供与前面准备的配置相匹配的网络设置（网卡名称、IP 地址、子网掩码、网关）
        （vSwitch 子网或公网 IP）。
    -   如果需要使用串口控制台进行远程访问，可按需配置。

    该工具会下载 Talos 安装镜像，提取内核与 initramfs，并在不修改磁盘的情况下
    （通过 kexec 机制）将节点引导进入 Talos Linux。

### 1.3. 引导进入 Talos Linux

`boot-to-talos` 执行完毕后，服务器将自动重启并进入维护模式的 Talos Linux。

对集群中的所有专用服务器重复相同流程。
当所有节点都已引导进入 Talos 后，继续下一节并使用 Talm 进行配置。

## 2. 安装 Kubernetes 集群

现在 Talos 已在维护模式下启动，接下来需要向其下发配置并搭建 Kubernetes 集群。
编写和应用 Talos 配置有[多种方式](/docs/v1.7/install/kubernetes/)。
本指南重点介绍 [Talm](https://github.com/cozystack/talm)，即 Cozystack 自研的 Talos 配置管理工具。

本节内容基于通用的 [Talm 指南](/docs/v1.7/install/kubernetes/talm/)，
但包含针对 Hetzner 的专用说明和示例。

### 2.1. 使用 Talm 准备节点配置

1.  如果尚未安装 Talm，请先为你的操作系统安装最新版本：

    ```bash
    curl -sSL https://github.com/cozystack/talm/raw/refs/heads/main/hack/install.sh | sh -s
    ```

1.  创建一个用于存放集群配置的目录，并在其中初始化 Talm 项目。

    注意，Talm 内置了 Cozystack 预设，通过 `--preset cozystack` 即可启用：

    ```bash
    mkdir -p hetzner-cluster
    cd hetzner-cluster
    talm init --preset cozystack --name hetzner
    ```

    此时 `hetzner-cluster` 目录中会生成一批文件。
    要了解每个文件的作用，请参阅
    [Talm 指南](/docs/v1.7/install/kubernetes/talm/#2-initialize-cluster-configuration)。

1.  编辑 `values.yaml`，修改以下配置项：

    -   `advertisedSubnets` 列表应包含 vSwitch 子网。
    -   `endpoint` 和 `floatingIP` 应使用该子网中尚未分配的 IP。
        此 IP 将用于通过 `talosctl` 和 `kubectl` 访问集群 API。
    -   `podSubnets` 和 `serviceSubnets` 应使用 Hetzner 云网络中的其他子网，
        且彼此之间以及与 vSwitch 子网不得重叠。

    ```yaml
    endpoint: "https://10.0.1.100:6443"
    clusterDomain: cozy.local
    # floatingIP points to the primary etcd node
    floatingIP: 10.0.1.100
    image: "ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}"
    podSubnets:
    - 10.244.0.0/16
    serviceSubnets:
    - 10.96.0.0/16
    advertisedSubnets:
    # vSwitch subnet
    - 10.0.1.0/24
    oidcIssuerUrl: ""
    certSANs: []
    ```

1.  根据模板和配置值生成节点配置文件：
    
    ```bash
    mkdir -p nodes
    talm template -e 12.34.56.101 -n 12.34.56.101 -t templates/controlplane.yaml -i > nodes/node1.yaml
    talm template -e 12.34.56.102 -n 12.34.56.102 -t templates/controlplane.yaml -i > nodes/node2.yaml
    talm template -e 12.34.56.103 -n 12.34.56.103 -t templates/controlplane.yaml -i > nodes/node3.yaml
    ```

    本指南假设你仅有三台专用服务器，因此它们都必须作为控制平面节点。
    如果你拥有更多服务器，希望将控制平面节点与工作节点分离，请使用 `templates/worker.yaml` 生成工作节点配置：

    ```bash
    taml template -e 12.34.56.104 -n 12.34.56.104 -t templates/worker.yaml -i > nodes/worker1.yaml
    ```

1.  编辑每个节点的配置文件，添加 VLAN 配置。

    以下 diff 仅供参考，请注意每个节点都应使用其自身的子网 IP：

    ```diff
    machine:
      network:
        interfaces:
          - deviceSelector:
            # ...
    -       vip:
    -         ip: 10.0.1.100
    +       vlans:
    +         - addresses:
    +             # different for each node
    +             - 10.0.1.101/24
    +           routes:
    +             - network: 10.0.0.0/16
    +               gateway: 10.0.1.1
    +           vlanId: 4000
    +           vip:
    +             ip: 10.0.1.100
    ```

### 2.2. 应用节点配置

1.  配置文件准备就绪后，向每个节点应用配置：

    ```bash
    talm apply -f nodes/node1.yaml -i
    talm apply -f nodes/node2.yaml -i
    talm apply -f nodes/node3.yaml -i
    ```

    该命令会初始化节点并建立经过认证的连接，此后便无需再使用 `-i`（`--insecure`）。
    如果命令执行成功，将返回节点的 IP：
    
    ```console
    $ talm apply -f nodes/node1.yaml -i
    - talm: file=nodes/node1.yaml, nodes=[12.34.56.101], endpoints=[12.34.56.101]
    ```

1.  等待所有节点完成重启，然后继续下一步。
    节点就绪后会开放 `50000` 端口，这表明节点已完成 Talos 安装并重启完毕。

    如果需要自动化检测节点就绪状态，可参考以下示例：

    ```bash
    timeout 60 sh -c 'until \
      nc -nzv 12.34.56.101 50000 && \
      nc -nzv 12.34.56.102 50000 && \
      nc -nzv 12.34.56.103 50000; \
      do sleep 1; done'
    ```
        
1.  从其中一个控制平面节点引导 Kubernetes 集群：
    
    ```bash
    talm bootstrap -f nodes/node1.yaml
    ```

1.  使用同一个控制平面节点生成用于访问集群的管理员 `kubeconfig`：

    ```bash
    talm kubeconfig -f nodes/node1.yaml
    ```

1.  将 `kubeconfig` 中的服务器 URL 修改为公网 IP：

    ```diff
      apiVersion: v1                                                                                                          
      clusters:                                                                                                               
      - cluster:                                                                                                              
    -     server: https://10.0.1.101:6443   
    +     server: https://12.34.56.101:6443   
    ```
    
1.  最后，设置 `KUBECONFIG` 环境变量或使用其他工具，使 `kubectl` 客户端能够访问该配置：

    ```bash
    export KUBECONFIG=$PWD/kubeconfig
    ```        

1.  使用新的 `kubeconfig` 检查集群是否可用：

    ```bash
    kubectl get ns
    ```

    示例输出：
    
    ```console
    NAME              STATUS   AGE
    default           Active   7m56s
    kube-node-lease   Active   7m56s
    kube-public       Active   7m56s
    kube-system       Active   7m56s
    ```

至此，你已在专用服务器上部署了 Talos Linux 和 Kubernetes 集群，
并获得了 `kubeconfig`，接下来可以使用 `kubectl` 访问集群并安装 Cozystack。

## 3. 安装 Cozystack

在 Hetzner 上部署 Cozystack 集群的最后阶段是在准备好的 Kubernetes 集群上安装 Cozystack。

### 3.1. 启动 Cozystack 安装程序

1.  安装 Cozystack operator：

    ```bash
    helm upgrade --install cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
      --version {{< version-pin "cozystack_version" >}} \
      --namespace cozy-system \
      --create-namespace
    ```

    该示例将安装程序固定在 Cozystack {{< version-pin "cozystack_tag" >}}。如需同一次要版本系列中的更新补丁版本，请从[发布页面](https://github.com/cozystack/cozystack/releases)选择所需标签。

1.  创建一个平台 Package 文件 **cozystack-platform.yaml**。

    注意，该文件复用了此前通过 Talm 生成 Talos 配置时在 `values.yaml` 中使用的 Pod 与 Service 子网。
    同时请注意，如何通过 `disabledPackages` 和 `enabledPackages` 将 Cozystack 默认的负载均衡器 MetalLB 替换为 RobotLB。

    请将 `example.org` 替换为你计划用于 Cozystack 平台的可路由完全限定域名（FQDN）。
    如果尚未准备好域名，可以使用带连字符格式的 [nip.io](https://nip.io/)。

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
            bundles:
              disabledPackages:
                - cozystack.metallb
              enabledPackages:
                - cozystack.hetzner-robotlb
            publishing:
              host: "example.org"
              apiServerEndpoint: "https://api.example.org:443"
              exposedServices:
                - dashboard
                - api
            networking:
              ## podSubnets from the node config
              podCIDR: "10.244.0.0/16"
              podGateway: "10.244.0.1"
              ## serviceSubnets from the node config
              serviceCIDR: "10.96.0.0/16"
    ```

1.  应用该平台 Package：

    ```bash
    kubectl apply -f cozystack-platform.yaml
    ```

    operator 会启动安装流程，该过程将持续一段时间。
    如果需要，你可以跟踪 operator 日志：

    ```bash
    kubectl logs -n cozy-system deploy/cozystack-operator -f
    ```

1.  检查安装状态：
    
    ```bash
    kubectl get hr -A
    ```

    安装完成后，所有服务的状态都会变为 `READY: True`：
    ```console
    NAMESPACE                        NAME                        AGE    READY   STATUS
    cozy-cert-manager                cert-manager                4m1s   True    Release reconciliation succeeded
    cozy-cert-manager                cert-manager-issuers        4m1s   True    Release reconciliation succeeded
    cozy-cilium                      cilium                      4m1s   True    Release reconciliation succeeded
    ...
    ```

### 3.2 使用 RobotLB 创建负载均衡器

Hetzner 要求使用其自身的 RobotLB 替代 Cozystack 默认的 MetalLB。
RobotLB 已作为 Cozystack 的一个组件完成安装并在集群中作为服务运行。
现在它需要一个令牌（token），以便在 Hetzner 中创建负载均衡器资源。

1.  为 RobotLB 创建 Hetzner API 令牌。

    打开 Hetzner 控制台，进入“Security”，创建一个具有 `Read` 和 `Write` 权限的令牌。

1.  将令牌传递给 RobotLB，以便在 Hetzner 中创建负载均衡器。

    使用该 Hetzner API 令牌在 Cozystack 中创建一个 Kubernetes Secret。

    -   如果使用**私有网络**（vSwitch），请指定网络名称：

        ```bash
        export ROBOTLB_HCLOUD_TOKEN="<token>"
        export ROBOTLB_DEFAULT_NETWORK="<network name>"

        kubectl create secret generic hetzner-robotlb-credentials \
          --namespace=cozy-hetzner-robotlb \
          --from-literal=ROBOTLB_HCLOUD_TOKEN="$ROBOTLB_HCLOUD_TOKEN" \
          --from-literal=ROBOTLB_DEFAULT_NETWORK="$ROBOTLB_DEFAULT_NETWORK"
        ```

    -   如果**仅使用公网 IP**（无 vSwitch），请省略 `ROBOTLB_DEFAULT_NETWORK`：

        ```bash
        export ROBOTLB_HCLOUD_TOKEN="<token>"

        kubectl create secret generic hetzner-robotlb-credentials \
          --namespace=cozy-hetzner-robotlb \
          --from-literal=ROBOTLB_HCLOUD_TOKEN="$ROBOTLB_HCLOUD_TOKEN"
        ```

        在这种情况下，RobotLB 会将节点的公网 IP（ExternalIP）用作负载均衡器目标。
        为此，节点必须已配置 ExternalIP 地址。
        最简单的实现方式是安装 [local-ccm](https://github.com/cozystack/local-ccm)，
        它会自动将公网 IP 分配到节点的 `.status.addresses` 字段。

    收到令牌后，Cozystack 中的 RobotLB 服务就会在 Hetzner 中创建一个负载均衡器。

### 3.3 使用 LINSTOR 配置存储

在 Hetzner 中配置 LINSTOR 与其他基础设施环境没有任何区别。
请遵循 Cozystack 教程中的[存储配置指南](/docs/v1.7/getting-started/install-cozystack/#3-configure-storage)。

### 3.4. 在根 Tenant 中启动服务

在根租户中启用基础服务（`etcd`、`monitoring` 和 `ingress`）：

```bash
kubectl patch -n tenant-root tenants.apps.cozystack.io root --type=merge -p '
{"spec":{
  "ingress": true,
  "monitoring": true,
  "etcd": true
}}'
```

## 注意事项与故障排查

{{% alert color="warning" %}}
⚠️ 如果在节点上启动 Talos Linux 时遇到问题，可能与 GRUB 配置中的串口控制台选项
`console=tty1 console=ttyS0` 有关。
请尝试重启进入救援模式，并从系统主磁盘（`$DISK1`）第三个分区的 GRUB 配置中移除这些选项。
{{% /alert %}}
