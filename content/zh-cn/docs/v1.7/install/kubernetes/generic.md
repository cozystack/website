---
title: 在通用 Kubernetes 上部署 Cozystack
linkTitle: 通用 Kubernetes
description: 如何在不使用 Talos Linux 的情况下，在 k3s、kubeadm、RKE2 或其他 Kubernetes 发行版上部署 Cozystack
weight: 50
source_digest: sha256:2c037e1814cc9b9771377afd01323a15a110550949f4c73246ba6cc14dfc328f
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何在 k3s、kubeadm 或 RKE2 等通用 Kubernetes 发行版上部署 Cozystack。
尽管 Talos Linux 仍是生产环境部署的推荐平台，但 Cozystack 也支持通过 `isp-full-generic` 变体或最小化的 `isp-slim-generic` 变体部署在其他 Kubernetes 发行版上（参见[变体说明](/docs/v1.7/operations/configuration/variants/#isp-slim-generic)）。

## 何时使用通用 Kubernetes

在以下场景中，可以考虑使用通用 Kubernetes 代替 Talos Linux：

- 已有现成的 Kubernetes 集群，希望使用 Cozystack 增强其功能
- 基础设施不支持 Talos Linux（例如部分云服务商或嵌入式系统）
- 需要 Talos 中未提供的特定 Linux 特性或软件包

对于新建的生产环境部署，由于 [Talos Linux](/docs/v1.7/guides/talos/) 在安全性和运维方面的优势，仍建议优先选择它。

## 前置条件

{{% alert color="warning" %}}
**启用 UEFI Secure Boot 的 Ubuntu 主机**需要在部署 Cozystack 之前预先安装 `drbd-dkms`。默认的 piraeus-operator 流程会在集群内编译 DRBD 并使用 `insmod` 加载未签名模块，而内核 lockdown 机制会以 `Key was rejected by service` 拒绝加载。具体解决方法请参见 [Ubuntu + Secure Boot](/docs/v1.7/install/kubernetes/ubuntu-secure-boot/)。
{{% /alert %}}

### 支持的发行版

Cozystack 已在以下发行版上完成测试：

- **k3s** v1.32+（推荐用于单节点和边缘部署）
- **kubeadm** v1.28+
- **RKE2** v1.28+

### 主机要求

- **操作系统**：Ubuntu 22.04+ 或 Debian 12+（内核 5.x+，使用 systemd）
- **架构**：amd64 或 arm64
- **硬件**：参见[硬件要求](/docs/v1.7/install/hardware-requirements/)

### 必需软件包

在所有节点上安装以下软件包：

```bash
apt-get update
apt-get install -y nfs-common open-iscsi multipath-tools
```

### 必需内核模块

加载 `br_netfilter` 模块（配置网桥 netfilter sysctl 参数所需）：

```bash
modprobe br_netfilter
echo "br_netfilter" > /etc/modules-load.d/br_netfilter.conf
```

### 必需服务

启用并启动以下服务：

```bash
systemctl enable --now iscsid
systemctl enable --now multipathd
```

## Sysctl 配置

{{% alert color="warning" %}}
⚠️ **关键**：以下 sysctl 设置是 Cozystack 正常运行的必要条件。
如果未配置这些参数，Kubernetes 组件会因 inotify watch 数量不足而失败。
{{% /alert %}}

创建 `/etc/sysctl.d/99-cozystack.conf`，写入以下内容：

```ini
# Inotify limits (critical for Cozystack)
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 8192
fs.inotify.max_queued_events = 65536

# Filesystem limits
fs.file-max = 2097152
fs.aio-max-nr = 1048576

# Network forwarding (required for Kubernetes)
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1

# VM tuning
vm.swappiness = 1
```

应用配置：

```bash
sysctl --system
```

## Kubernetes 配置

Cozystack 自行管理网络（Cilium/KubeOVN）、存储（LINSTOR）和 Ingress（NGINX）。
因此，Kubernetes 发行版必须配置为**不安装**这些组件。

### 必需配置

| 组件 | 要求 |
| ----------- | ------------- |
| CNI | **禁用**——Cozystack 会部署 Cilium 或 KubeOVN |
| Ingress Controller | **禁用**——Cozystack 会部署 NGINX |
| Storage Provisioner | **禁用**——Cozystack 会部署 LINSTOR |
| kube-proxy | **禁用**——由 Cilium 替代 |
| 集群域名 | 必须为 `cozy.local` |

{{< tabs name="kubernetes_distributions" >}}
{{% tab name="k3s" %}}

安装 k3s 时使用以下参数：

```bash
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server \
  --disable=traefik \
  --disable=servicelb \
  --disable=local-storage \
  --disable=metrics-server \
  --disable=network-policy \
  --disable=kube-proxy \
  --flannel-backend=none \
  --cluster-domain=cozy.local \
  --tls-san=<YOUR_NODE_IP> \
  --kubelet-arg=max-pods=220" sh -
```

将 `<YOUR_NODE_IP>` 替换为你的节点 IP 地址。

{{% /tab %}}
{{% tab name="kubeadm" %}}

创建 kubeadm 配置文件：

```yaml
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
networking:
  podSubnet: "10.244.0.0/16"
  serviceSubnet: "10.96.0.0/16"
  dnsDomain: "cozy.local"
---
apiVersion: kubeproxy.config.k8s.io/v1alpha1
kind: KubeProxyConfiguration
mode: "none"  # Cilium will replace kube-proxy
```

在不安装默认 CNI 的情况下初始化集群：

```bash
kubeadm init --config kubeadm-config.yaml --skip-phases=addon/kube-proxy
```

运行 `kubeadm init` 后请勿手动安装 CNI 插件——Cozystack 会自动部署 Kube-OVN 和 Cilium（在 `isp-slim-generic` 上仅部署 Cilium）。

{{% /tab %}}
{{% tab name="RKE2" %}}

创建 `/etc/rancher/rke2/config.yaml`：

```yaml
cni: none
disable:
  - rke2-ingress-nginx
  - rke2-metrics-server
cluster-domain: cozy.local
disable-kube-proxy: true
```

{{% /tab %}}
{{< /tabs >}}

## 安装 Cozystack

### 1. 应用 CRD

下载并应用自定义资源定义（CRD）：

```bash
kubectl apply -f https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/cozystack-crds.yaml
```

### 2. 部署 Cozystack Operator

下载通用版 operator 清单，替换 API 服务器地址占位符并应用：

```bash
curl -fsSL https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/cozystack-operator-generic.yaml \
  | sed 's/REPLACE_ME/<YOUR_NODE_IP>/' \
  | kubectl apply -f -
```

将 `<YOUR_NODE_IP>` 替换为你的 Kubernetes API 服务器 IP 地址（仅填 IP，不含协议或端口）。

该清单包含 operator Deployment、带有 API 服务器地址的 `cozystack-operator-config` ConfigMap 以及 `PackageSource` 资源。

### 3. 创建平台 Package

待 operator 启动并完成 `PackageSource` 调谐（reconcile）后，创建 `Package` 资源以触发平台安装。

{{% alert color="warning" %}}
:warning: **重要**：`podCIDR` 和 `serviceCIDR` 的值**必须与**你的 Kubernetes 集群配置一致。在 `isp-slim-generic` 上不会使用这两个字段，但集群仍需为节点分配 Pod CIDR（即上述 kubeadm 配置中的 `networking.podSubnet`）。
不同发行版的默认值如下：

- **k3s**：`10.42.0.0/16`（Pod）、`10.43.0.0/16`（Service）
- **kubeadm**：`10.244.0.0/16`（Pod）、`10.96.0.0/16`（Service）
- **RKE2**：`10.42.0.0/16`（Pod）、`10.43.0.0/16`（Service）
{{% /alert %}}

以下为 **k3s** 的示例（其他发行版请相应调整 CIDR）：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
  # Package is cluster-scoped — no namespace needed
spec:
  variant: isp-full-generic
  components:
    platform:
      values:
        publishing:
          host: "example.com"
          apiServerEndpoint: "https://<YOUR_NODE_IP>:6443"
        networking:
          podCIDR: "10.42.0.0/16"
          podGateway: "10.42.0.1"
          serviceCIDR: "10.43.0.0/16"
          joinCIDR: "100.64.0.0/16"
```

根据实际情况调整参数：

| 字段 | 说明 |
| ------- | ------------- |
| `publishing.host` | Cozystack 服务使用的域名 |
| `publishing.apiServerEndpoint` | Kubernetes API 端点 URL |
| `networking.podCIDR` | Pod 网络 CIDR（必须与 k8s 配置一致） |
| `networking.podGateway` | Pod CIDR 中的第一个可用 IP（例如 `10.42.0.0/16` 对应 `10.42.0.1`） |
| `networking.serviceCIDR` | Service 网络 CIDR（必须与 k8s 配置一致） |
| `networking.joinCIDR` | 用于嵌套集群通信的网络 |

应用该清单：

```bash
kubectl apply -f cozystack-platform-package.yaml
```

{{% alert color="info" %}}
Package 名称**必须**与 PackageSource 名称（`cozystack.cozystack-platform`）一致。
可通过 `kubectl get packagesource` 查看可用的 PackageSource。
{{% /alert %}}

### 4. 监控安装进度

查看安装进度日志：

```bash
kubectl logs -n cozy-system deploy/cozystack-operator -f
```

检查 HelmRelease 状态：

```bash
kubectl get hr -A
```

{{% alert color="info" %}}
在初始部署的前几分钟内，Cilium 及其他核心组件仍在调谐中，HelmRelease 可能会显示 `ExternalArtifact not found` 或 `dependency is not ready` 等错误。这是正常现象，请等待几分钟后再次检查。
{{% /alert %}}

可以等待所有节点变为 Ready 状态，以验证 Cilium 已完成部署且节点网络就绪：

```bash
kubectl wait --for=condition=Ready nodes --all --timeout=300s
```

## 示例：Ansible Playbook

以下是一个最小化的 Ansible playbook，用于准备节点并部署 Cozystack。

首先安装必需的 Ansible collection：

```bash
ansible-galaxy collection install ansible.posix community.general kubernetes.core ansible.utils
```

### 节点准备 Playbook

```yaml
---
- name: Prepare nodes for Cozystack
  hosts: all
  become: true
  tasks:
    - name: Load br_netfilter module
      community.general.modprobe:
        name: br_netfilter
        persistent: present

    - name: Install required packages
      ansible.builtin.apt:
        name:
          - nfs-common
          - open-iscsi
          - multipath-tools
        state: present
        update_cache: true

    - name: Configure sysctl for Cozystack
      ansible.posix.sysctl:
        name: "{{ item.name }}"
        value: "{{ item.value }}"
        sysctl_set: true
        state: present
        reload: true
      loop:
        - { name: fs.inotify.max_user_watches, value: "524288" }
        - { name: fs.inotify.max_user_instances, value: "8192" }
        - { name: fs.inotify.max_queued_events, value: "65536" }
        - { name: fs.file-max, value: "2097152" }
        - { name: fs.aio-max-nr, value: "1048576" }
        - { name: net.ipv4.ip_forward, value: "1" }
        - { name: net.ipv4.conf.all.forwarding, value: "1" }
        - { name: net.bridge.bridge-nf-call-iptables, value: "1" }
        - { name: net.bridge.bridge-nf-call-ip6tables, value: "1" }
        - { name: vm.swappiness, value: "1" }

    - name: Enable iscsid service
      ansible.builtin.systemd:
        name: iscsid
        enabled: true
        state: started

    - name: Enable multipathd service
      ansible.builtin.systemd:
        name: multipathd
        enabled: true
        state: started
```

### Cozystack 部署 Playbook

此示例使用 k3s 的默认 CIDR。若使用 kubeadm（`10.244.0.0/16`、`10.96.0.0/16`）或自定义配置，请相应修改。

```yaml
---
- name: Deploy Cozystack
  hosts: localhost
  connection: local
  vars:
    cozystack_root_host: "example.com"
    cozystack_api_host: "10.0.0.1"
    cozystack_api_port: "6443"
    # k3s defaults - adjust for kubeadm (10.244.0.0/16, 10.96.0.0/16)
    cozystack_pod_cidr: "10.42.0.0/16"
    cozystack_svc_cidr: "10.43.0.0/16"
  tasks:
    - name: Apply Cozystack CRDs
      ansible.builtin.command:
        cmd: kubectl apply -f https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/cozystack-crds.yaml
      changed_when: true

    - name: Download and apply Cozystack operator manifest
      ansible.builtin.shell:
        cmd: >
          curl -fsSL https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/cozystack-operator-generic.yaml
          | sed 's/REPLACE_ME/{{ cozystack_api_host }}/'
          | kubectl apply -f -
      changed_when: true

    - name: Wait for PackageSource to be ready
      kubernetes.core.k8s_info:
        api_version: cozystack.io/v1alpha1
        kind: PackageSource
        name: cozystack.cozystack-platform
      register: pkg_source
      until: >
        pkg_source.resources | length > 0 and
        (
          pkg_source.resources[0].status.conditions
          | selectattr('type', 'equalto', 'Ready')
          | map(attribute='status')
          | first
          | default('False')
        ) == "True"
      retries: 30
      delay: 10

    - name: Create Platform Package
      kubernetes.core.k8s:
        state: present
        definition:
          apiVersion: cozystack.io/v1alpha1
          kind: Package
          metadata:
            name: cozystack.cozystack-platform
          spec:
            variant: isp-full-generic
            components:
              platform:
                values:
                  publishing:
                    host: "{{ cozystack_root_host }}"
                    apiServerEndpoint: "https://{{ cozystack_api_host }}:{{ cozystack_api_port }}"
                  networking:
                    podCIDR: "{{ cozystack_pod_cidr }}"
                    podGateway: "{{ cozystack_pod_cidr | ansible.utils.ipaddr('1') | ansible.utils.ipaddr('address') }}"
                    serviceCIDR: "{{ cozystack_svc_cidr }}"
                    joinCIDR: "100.64.0.0/16"
```

## 故障排查

### linstor-scheduler 镜像标签无效

**症状**：linstor-scheduler Pod 出现 `InvalidImageName` 错误。

**原因**：k3s 版本格式（例如 `v1.35.0+k3s1`）包含 `+` 字符，在 Docker 镜像标签中无效。

**解决方案**：此问题已在 Cozystack v1.0.0+ 中修复，请确保使用最新版本。

### KubeOVN 无法调度

**症状**：ovn-central Pod 卡在 Pending 状态。

**原因**：KubeOVN 使用 Helm `lookup` 查找控制平面节点，在全新集群上可能会失败。

**解决方案**：确保平台 Package 中显式配置了 `MASTER_NODES`：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full-generic
  components:
    platform:
      values:
        networking:
          kubeovn:
            MASTER_NODES: "<YOUR_CONTROL_PLANE_IP>"
```

键名为 `kubeovn`（无连字符），与 `packages/core/platform/values.yaml` 中的字段一致——另请参见平台 Package 参考文档中的 [`networking.kubeovn.MASTER_NODES`](/docs/v1.7/operations/configuration/platform-package/)。

### Cilium 无法连接 API 服务器

**症状**：Cilium Pod 处于 CrashLoopBackOff 状态并报 API 连接错误。

**原因**：单节点集群或非标准 API 端点需要显式配置。

**解决方案**：确认平台 Package 中包含正确的 API 服务器设置：

```yaml
spec:
  components:
    networking:
      values:
        cilium:
          k8sServiceHost: "<YOUR_API_HOST>"
          k8sServicePort: "6443"
```

### Inotify 限制错误

**症状**：Pod 因“too many open files”或 inotify 错误而失败。

**原因**：Linux 默认的 inotify 限制对于 Kubernetes 来说过低。

**解决方案**：应用 [Sysctl 配置](#sysctl-配置)章节中的 sysctl 设置并重启节点。

## 后续步骤

Cozystack 安装完成后：

1. [使用 LINSTOR 配置存储](/docs/v1.7/getting-started/install-cozystack/#3-configure-storage)
2. [配置根租户](/docs/v1.7/getting-started/install-cozystack/#51-setup-root-tenant-services)
3. [部署第一个应用](/docs/v1.7/applications/)

## 参考资料

- [PR #1939: Non-Talos Kubernetes Support](https://github.com/cozystack/cozystack/pull/1939)
- [Issue #1950: Complete non-Talos Support](https://github.com/cozystack/cozystack/issues/1950)
- [k3s 文档](https://docs.k3s.io/)
- [kubeadm 文档](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/)
