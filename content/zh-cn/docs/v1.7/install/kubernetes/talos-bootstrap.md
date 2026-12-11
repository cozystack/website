---
title: 使用 talos-bootstrap 脚本引导 Cozystack 集群
linkTitle: talos-bootstrap
description: '`talos-bootstrap` 是由 Cozystack 开发者编写的分步集群引导 CLI 工具。<br> 推荐用于首次部署。'
weight: 10
aliases:
- /docs/v1.7/talos/bootstrap/talos-bootstrap
- /docs/v1.7/talos/configuration/talos-bootstrap
- /docs/v1.7/operations/talos/configuration/talos-bootstrap
source_digest: sha256:ed336489abf545532ca7188cdc8bfc4514993ade1198316bda9b2ab24237096a
l10n: mt
translation_review: auto-reviewed
---

[talos-bootstrap](https://github.com/cozystack/talos-bootstrap/) 是一款用于在 Talos OS 上引导 Kubernetes 集群的交互式脚本。

该脚本由 Cozystack 开发者编写，旨在以更友好的方式简化在裸金属节点上安装 Talos Linux 的流程。

## 1. 安装依赖

请先安装以下依赖工具：

- `talosctl`
- `dialog`
- `nmap`

从 [发布页面](https://github.com/cozystack/talos-bootstrap/releases) 或直接从主干分支下载最新版本的 `talos-bootstrap`：

```bash
curl -fsSL -o /usr/local/bin/talos-bootstrap \
    https://github.com/cozystack/talos-bootstrap/raw/master/talos-bootstrap
chmod +x /usr/local/bin/talos-bootstrap
talos-bootstrap --help
```

## 2. 准备配置文件

1.  首先为新集群创建一个配置目录：

    ```bash
    mkdir -p cluster1
    cd cluster1
    ```

1.  参考以下示例创建包含通用节点设置的配置补丁文件 `patch.yaml`：

    ```yaml
    machine:
      kubelet:
        nodeIP:
          validSubnets:
          - 192.168.100.0/24
        extraConfig:
          maxPods: 512
      sysctls:
        net.ipv4.neigh.default.gc_thresh1: "4096"
        net.ipv4.neigh.default.gc_thresh2: "8192"
        net.ipv4.neigh.default.gc_thresh3: "16384"
      kernel:
        modules:
        - name: openvswitch
        - name: drbd
          parameters:
            - usermode_helper=disabled
        - name: drbd_transport_tcp
        - name: zfs
        - name: spl
        - name: vfio_pci
        - name: vfio_iommu_type1
      install:
        image: ghcr.io/cozystack/cozystack/talos:{{< version-pin "talos" >}}
      registries:
        mirrors:
          docker.io:
            endpoints:
            - https://mirror.gcr.io
      files:
      - content: |
          [plugins]
            [plugins."io.containerd.grpc.v1.cri"]
              device_ownership_from_security_context = true
            [plugins."io.containerd.cri.v1.runtime"]
              device_ownership_from_security_context = true
        path: /etc/cri/conf.d/20-customization.part
        op: create
      - op: overwrite
        path: /etc/lvm/lvm.conf
        permissions: 0o644
        content: |
          backup {
            backup = 0
            archive = 0
          }
          devices {
            global_filter = [ "r|^/dev/drbd.*|", "r|^/dev/dm-.*|", "r|^/dev/zd.*|", "r|^/dev/loop.*|" ]
          }

    cluster:
      network:
        cni:
          name: none
        dnsDomain: cozy.local
        podSubnets:
        - 10.244.0.0/16
        serviceSubnets:
        - 10.96.0.0/16
    ```

    {{% alert title="请勿更改这些条目中的 op 字段" color="warning" %}}
    Talos 会拒绝在 `/var` 之外对任何文件使用 `op: create`，并返回错误 `create operation not allowed outside of /var`——唯一的例外是经过特殊处理的 `/etc/cri/conf.d/20-customization.part`。由于节点上已存在 `/etc/lvm/lvm.conf`，因此必须使用 `op: overwrite`。修改该 op 值（或将 `create` 指向其他 `/etc` 路径）会导致 `WriteUserFiles` 启动步骤失败：节点会暂停并陷入重启循环，而 `talosctl bootstrap` 仅会提示 `bootstrap is not available yet`，没有明显的原因说明。
    {{% /alert %}}

1.  创建另一个配置补丁文件 `patch-controlplane.yaml`，用于存放控制平面节点的专属设置：

    ```yaml
    machine:
      nodeLabels:
        node.kubernetes.io/exclude-from-external-load-balancers:
          $patch: delete
    cluster:
      allowSchedulingOnControlPlanes: true
      controllerManager:
        extraArgs:
          bind-address: 0.0.0.0
      scheduler:
        extraArgs:
          bind-address: 0.0.0.0
      apiServer:
        certSANs:
        - 127.0.0.1
      proxy:
        disabled: true
      discovery:
        enabled: false
      etcd:
        advertisedSubnets:
        - 192.168.100.0/24
    ```

1.  若要配置 Keycloak 作为 OIDC 提供方，请在 `patch-controlplane.yaml` 中添加以下配置段，并将 `example.com` 替换为你的域名：

    ```yaml
    cluster:
      apiServer:
        extraArgs:
        oidc-issuer-url: "https://keycloak.example.com/realms/cozy"
        oidc-client-id: "kubernetes"
        oidc-username-claim: "preferred_username"
        oidc-groups-claim: "groups"
    ```

## 3. 引导并访问集群

配置文件准备就绪后，对集群中的每个节点运行 `talos-bootstrap`：

```bash
# in the cluster config directory
talos-bootstrap install
```

{{% alert color="warning" %}}
⚠️ 如果节点运行在外部网络中，必须在参数中显式指定每个节点：
```bash
talos-bootstrap install -n 1.2.3.4
```

其中 `1.2.3.4` 是远程节点的 IP 地址。
{{% /alert %}}

{{% alert color="info" %}}
`talos-bootstrap` 会在集群中第一个配置的节点上启用引导（bootstrap）。
如果需要重新引导 etcd 集群，请从 `cluster.conf` 文件中删除 `BOOTSTRAP_ETCD=false` 一行。
{{% /alert %}}

对集群中的其他节点重复此步骤。

完成 `install` 命令后，`talos-bootstrap` 会将集群配置保存为 `./kubeconfig`。

导出 `KUBECONFIG` 环境变量，使 `kubectl` 使用这份新配置：

```bash
export KUBECONFIG=$PWD/kubeconfig
```

{{% alert color="info" %}}
若要使此 `kubeconfig` 永久生效，可以将其设为默认配置（`~/.kube/config`）、使用 `kubectl config use-context`，或采用其他方式。
详情请查看 [Kubernetes 集群访问文档](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/)。
{{% /alert %}}

使用新的 `kubeconfig` 检查集群是否可用：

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

{{% alert color="info" %}}
⚠️ 所有节点此时都会显示为 `READY: False`，这在此阶段属于正常现象。
这是因为在上一步中禁用了默认 CNI 插件，以便后续由 Cozystack 安装自己的 CNI 插件。
{{% /alert %}}


## 后续步骤

至此，Kubernetes 集群已完成引导，随时可以安装 Cozystack。
要完成部署，请继续按照部署指南操作，从[安装 Cozystack](/docs/v1.7/getting-started/install-cozystack/) 章节开始。
