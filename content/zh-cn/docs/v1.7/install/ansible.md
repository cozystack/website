---
title: 使用 Ansible 自动化安装
linkTitle: Ansible
description: 使用 cozystack.installer Ansible 集合在通用 Kubernetes 上部署 Cozystack
weight: 45
source_digest: sha256:8ca3f40c540d186c75a8c8dc73ed5308bc9f2545f41b443ad7e71b6a28a42738
l10n: mt
translation_review: auto-reviewed
---

[`cozystack.installer`](https://github.com/cozystack/ansible-cozystack) Ansible 集合可自动化完成整个部署流程：操作系统准备、k3s 集群引导以及 Cozystack 安装。它适用于在运行标准 Linux 发行版的裸金属服务器或虚拟机上部署 Cozystack。

## 适用场景

在以下情况下可考虑使用此方案：

- 希望实现从裸操作系统到运行中 Cozystack 的全自动化、可重复部署
- 在通用 Linux（Ubuntu、Debian、RHEL、Rocky、openSUSE）而非 Talos Linux 上部署
- 希望通过单个清单（inventory）文件管理多个节点

如需不使用 Ansible 的手动安装步骤，请参阅[通用 Kubernetes](/docs/v1.7/install/kubernetes/generic/) 指南。

## 前置条件

### 控制节点

- Python >= 3.9
- Ansible >= 2.15

### 目标节点

- **操作系统**：Ubuntu/Debian、RHEL 8+/CentOS Stream 8+/Rocky/Alma 或 openSUSE/SLE
- **架构**：amd64 或 arm64
- **SSH 访问**：具备免密 sudo 权限
- CPU、内存和磁盘规格请参阅[硬件要求](/docs/v1.7/install/hardware-requirements/)

## 安装步骤

### 1. 安装 Ansible 集合

```bash
ansible-galaxy collection install git+https://github.com/cozystack/ansible-cozystack.git
```

安装所需的依赖集合。由于打包的集合中不包含 `requirements.yml` 文件，请从仓库下载：

```bash
curl --silent --location --output /tmp/requirements.yml \
  https://raw.githubusercontent.com/cozystack/ansible-cozystack/main/requirements.yml
ansible-galaxy collection install --requirements-file /tmp/requirements.yml
```

该命令将安装以下依赖：

- `ansible.posix`、`community.general`、`kubernetes.core`——来自 Ansible Galaxy
- [`k3s.orchestration`](https://github.com/k3s-io/k3s-ansible)——k3s 部署集合，从 Git 安装

### 2. 创建清单文件

创建 `inventory.yml` 文件。每个节点的**内部（私有）IP** 必须用作主机键（host key），因为 KubeOVN 通过 `NODE_IPS` 验证主机 IP。公网 IP（如与内网 IP 不同）则配置在 `ansible_host` 中。

```yaml
cluster:
  children:
    server:
      hosts:
        10.0.0.10:
          ansible_host: 203.0.113.10
    agent:
      hosts:
        10.0.0.11:
          ansible_host: 203.0.113.11
        10.0.0.12:
          ansible_host: 203.0.113.12

  vars:
    ansible_port: 22
    ansible_user: ubuntu

    # k3s settings — check https://github.com/k3s-io/k3s/releases for available versions
    k3s_version: v1.35.0+k3s3
    token: "CHANGE_ME"  # REPLACE with a strong random secret
    api_endpoint: "10.0.0.10"
    cluster_context: my-cluster

    # Cozystack settings
    cozystack_api_server_host: "10.0.0.10"
    cozystack_root_host: "cozy.example.com"
    cozystack_platform_variant: "isp-full-generic"
    # cozystack_k3s_extra_args: "--tls-san=203.0.113.10"  # add public IP if nodes are behind NAT
```

{{% alert color="warning" %}}
**请将 `token` 替换为高强度随机密钥。**该令牌用于 k3s 节点加入集群并授予完全集群访问权限。可使用 `openssl rand -hex 32` 生成。
{{% /alert %}}

{{% alert color="warning" %}}
**务必显式锁定 `cozystack_chart_version`。**该集合附带的默认版本可能与你计划部署的发行版不一致。请在清单文件中明确设置版本号，以避免意外升级：

```yaml
cozystack_chart_version: "{{< version-pin "cozystack_version" >}}"
```

在 [Cozystack 发布页面](https://github.com/cozystack/cozystack/releases)查看可用版本。
{{% /alert %}}

### 3. 创建 Playbook

创建一个 `site.yml` 文件，将操作系统准备、k3s 部署和 Cozystack 安装串联起来。

该集合仓库的 [`examples/`](https://github.com/cozystack/ansible-cozystack/tree/main/examples) 目录中包含各受支持操作系统家族的准备 Playbook 示例。将与目标操作系统对应的文件复制到项目目录，然后作为本地文件引用：

{{< tabs name="prepare_playbook" >}}
{{% tab name="Ubuntu / Debian" %}}

从 [examples/ubuntu/](https://github.com/cozystack/ansible-cozystack/tree/main/examples/ubuntu) 复制 `prepare-ubuntu.yml`，然后创建 `site.yml`：

```yaml
- name: Prepare nodes
  ansible.builtin.import_playbook: prepare-ubuntu.yml

- name: Deploy k3s cluster
  ansible.builtin.import_playbook: k3s.orchestration.site

- name: Install Cozystack
  ansible.builtin.import_playbook: cozystack.installer.site
```

{{% /tab %}}
{{% tab name="RHEL / Rocky / Alma" %}}

从 [examples/rhel/](https://github.com/cozystack/ansible-cozystack/tree/main/examples/rhel) 复制 `prepare-rhel.yml`，然后创建 `site.yml`：

```yaml
- name: Prepare nodes
  ansible.builtin.import_playbook: prepare-rhel.yml

- name: Deploy k3s cluster
  ansible.builtin.import_playbook: k3s.orchestration.site

- name: Install Cozystack
  ansible.builtin.import_playbook: cozystack.installer.site
```

{{% /tab %}}
{{% tab name="openSUSE / SLE" %}}

从 [examples/suse/](https://github.com/cozystack/ansible-cozystack/tree/main/examples/suse) 复制 `prepare-suse.yml`，然后创建 `site.yml`：

```yaml
- name: Prepare nodes
  ansible.builtin.import_playbook: prepare-suse.yml

- name: Deploy k3s cluster
  ansible.builtin.import_playbook: k3s.orchestration.site

- name: Install Cozystack
  ansible.builtin.import_playbook: cozystack.installer.site
```

{{% /tab %}}
{{< /tabs >}}

### 4. 运行 Playbook

```bash
ansible-playbook --inventory inventory.yml site.yml
```

该 Playbook 会自动执行以下步骤：

1. **准备节点**——安装必需的软件包（`nfs-common`、`open-iscsi`、`multipath-tools`），配置 sysctl 参数，启用存储服务
2. **部署 k3s**——以兼容 Cozystack 的配置引导 k3s 集群（禁用内置 Traefik、ServiceLB、kube-proxy 和 Flannel；设置 `cluster-domain=cozy.local`）
3. **安装 Cozystack**——安装 Helm 及 helm-diff 插件（用于幂等升级），部署 `cozy-installer` chart，等待 Operator 和 CRD 就绪，然后创建平台 Package

## 配置参考

### 核心变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `cozystack_api_server_host` | *（必填）* | 控制平面节点的内部 IP。 |
| `cozystack_chart_version` | `{{< version-pin "cozystack_version" >}}` | Cozystack Helm chart 的版本。**请显式锁定此版本。** |
| `cozystack_platform_variant` | `isp-full-generic` | 平台变体：`default`、`isp-full`、`isp-hosted`、`isp-full-generic`、`isp-slim`、`isp-slim-generic`、`isp-hosted-slim`。在 k3s 上请使用 `-generic` 变体：`isp-full-generic`，或使用 `isp-slim-generic` 进行最小化安装。 |
| `cozystack_root_host` | `""` | Cozystack 服务使用的域名。留空则跳过发布配置。 |

### 网络配置

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `cozystack_pod_cidr` | `10.42.0.0/16` | Pod CIDR 网段。 |
| `cozystack_pod_gateway` | `10.42.0.1` | Pod 网络网关。 |
| `cozystack_svc_cidr` | `10.43.0.0/16` | Service CIDR 网段。 |
| `cozystack_join_cidr` | `100.64.0.0/16` | 节点间通信使用的 Join CIDR。 |
| `cozystack_api_server_port` | `6443` | Kubernetes API 服务器端口。 |

### 高级配置

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `cozystack_chart_ref` | `oci://ghcr.io/cozystack/cozystack/cozy-installer` | Helm chart 的 OCI 引用地址。 |
| `cozystack_operator_variant` | `generic` | Operator 变体：`generic`、`talos`、`hosted`。 |
| `cozystack_namespace` | `cozy-system` | Cozystack Operator 和资源的命名空间。 |
| `cozystack_release_name` | `cozy-installer` | Helm release 名称。 |
| `cozystack_release_namespace` | `kube-system` | 存储 Helm release Secret 的命名空间（并非 Operator 所在命名空间）。 |
| `cozystack_kubeconfig` | `/etc/rancher/k3s/k3s.yaml` | 目标节点上 kubeconfig 文件的路径。 |
| `cozystack_create_platform_package` | `true` | 安装 chart 后是否创建平台 Package。 |
| `cozystack_helm_version` | `3.17.3` | 在目标节点上安装的 Helm 版本。 |
| `cozystack_helm_binary` | `/usr/local/bin/helm` | 目标节点上 Helm 二进制文件的路径。 |
| `cozystack_helm_diff_version` | `3.12.5` | helm-diff 插件的版本。 |
| `cozystack_operator_wait_timeout` | `300` | 等待 Operator 就绪的超时时间（秒）。 |

### 准备 Playbook 变量

示例准备 Playbook（从 `examples/` 目录复制）还支持以下额外变量：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `cozystack_flush_iptables` | `false` | 在安装前清空 iptables INPUT 链。适用于默认防火墙规则较为严格的云服务商。 |
| `cozystack_k3s_extra_args` | `""` | 传递给 k3s server 的额外参数（例如，针对位于 NAT 后的节点设置 `--tls-san=<PUBLIC_IP>`）。 |

## 验证部署

Playbook 执行完成后，在第一个 server 节点上验证部署状态：

```bash
# Check operator
kubectl get deployment cozystack-operator --namespace cozy-system

# Check Platform Package
kubectl get packages.cozystack.io cozystack.cozystack-platform

# Check all pods
kubectl get pods --all-namespaces
```

## 幂等性

该 Playbook 具有幂等性——重复运行不会重新应用未发生变更的资源。仅当通过 `kubectl diff` 检测到差异时，才会重新应用平台 Package。
