---
title: 使用 talosctl 引导 Cozystack 集群
linkTitle: talosctl
description: '`talosctl` 是 Talos Linux 的默认 CLI 工具，需要编写更多样板配置，但提供完全的配置灵活性。'
weight: 15
aliases:
- /docs/v1.7/talos/bootstrap/talosctl
- /docs/v1.7/talos/configuration/talosctl
- /docs/v1.7/operations/talos/configuration/talosctl
source_digest: sha256:4f7f566dd92a55f10a610e9e650225aae4d43d87558eb3cd2ddfe681e718273f
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何使用管理 Talos 的专用命令行工具 `talosctl`，准备用于部署 Cozystack 的 Talos Linux 集群。

## 前置条件

在开始本指南之前，应已在多个节点上从 ISO 启动 Talos OS，但尚未对其进行初始化（引导）。
这些节点应位于同一子网中，或具有公网 IP。

本指南使用以下示例：集群节点位于子网 `192.168.123.0/24` 中，IP 地址分别为：

- `192.168.123.11`
- `192.168.123.12`
- `192.168.123.13`

IP `192.168.123.10` 是一个不属于任何单个节点的内部地址，由 Talos 创建并用作 VIP。

{{% alert color="info" %}}
如果使用 DHCP，你可能不清楚节点分配到的 IP 地址。
可以使用 `nmap` 并指定网络掩码（本例中为 `192.168.123.0/24`）来查找它们：

```bash
nmap -Pn -n -p 50000 192.168.123.0/24 -vv | grep 'Discovered'
```

示例输出：

```console
Discovered open port 50000/tcp on 192.168.123.11
Discovered open port 50000/tcp on 192.168.123.12
Discovered open port 50000/tcp on 192.168.123.13
```
{{% /alert %}}

## 1. 准备配置文件

1.  首先为新集群创建一个配置目录：

    ```bash
    mkdir -p cluster1
    cd cluster1
    ```

1.  生成密钥文件。
    这些密钥稍后将注入配置中，用于与 Talos 节点建立经过身份验证的连接：

    ```bash
    talosctl gen secrets
    ```

1.  创建配置补丁文件 `patch.yaml`：

    ```yaml
    machine:
      kubelet:
        nodeIP:
          validSubnets:
          - 192.168.123.0/24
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
      apiServer:
        extraArgs:
          oidc-issuer-url: "https://keycloak.example.org/realms/cozy"
          oidc-client-id: "kubernetes"
          oidc-username-claim: "preferred_username"
          oidc-groups-claim: "groups"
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

    注意，`machine.network.interfaces[0].vip.ip` 中填写的是 VIP 地址：

    ```yaml
    machine:
      nodeLabels:
        node.kubernetes.io/exclude-from-external-load-balancers:
          $patch: delete
      network:
        interfaces:
        - interface: eth0
          vip:
            ip: 192.168.123.10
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
        - 192.168.123.0/24
    ```


## 2. 生成节点配置文件

补丁文件准备就绪后，为各个节点生成配置文件。
注意这里会用到上一步生成的三个文件：`secrets.yaml`、`patch.yaml` 和 `patch-controlplane.yaml`。

URL `192.168.123.10:6443` 中的 IP 即上文提到的 VIP，端口 `6443` 是标准的 Kubernetes API 端口。

```bash
talosctl gen config \
    cozystack https://192.168.123.10:6443 \
    --with-secrets secrets.yaml \
    --config-patch=@patch.yaml \
    --config-patch-control-plane @patch-controlplane.yaml
export TALOSCONFIG=$PWD/talosconfig
```

`192.168.123.11`、`192.168.123.12` 和 `192.168.123.13` 为集群节点。
在此配置中，所有节点均为管理节点。

## 3. 应用节点配置

将配置应用到所有节点（不仅仅是管理节点）：

```
talosctl apply -f controlplane.yaml -n 192.168.123.11 -e 192.168.123.11 -i
talosctl apply -f controlplane.yaml -n 192.168.123.12 -e 192.168.123.12 -i
talosctl apply -f controlplane.yaml -n 192.168.123.13 -e 192.168.123.13 -i
```

后续还可以使用以下选项：

- `--dry-run` ——演练模式，显示与现有配置的差异而不实际变更。
- `-m try` ——试用模式，将在 1 分钟后自动回滚配置。

### 3.1. 等待节点重启

等待所有节点完成重启。
移除安装介质（例如 U 盘），确保节点从内部磁盘启动。

就绪的节点会开放端口 50000，这表明节点已完成 Talos 配置并重新启动。

如果需要在脚本中等待节点就绪，可参考以下示例：

```bash
timeout 60 sh -c 'until nc -nzv 192.168.123.11 50000 && \
  nc -nzv 192.168.123.12 50000 && \
  nc -nzv 192.168.123.13 50000; \
  do sleep 1; done'
```

## 4. 引导并访问集群

在单个控制平面节点上运行 `talosctl bootstrap` 即可引导整个集群：

```bash
talosctl bootstrap -n 192.168.123.11 -e 192.168.123.11
```

要访问集群，请生成管理员 `kubeconfig`：

```bash
talosctl kubeconfig -n 192.168.123.11 -e 192.168.123.11 kubeconfig
```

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
