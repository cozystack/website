---
title: 如何在 Oracle Cloud Infrastructure 上安装 Cozystack
linkTitle: Oracle Cloud
description: 如何在 Oracle Cloud Infrastructure 上安装 Cozystack
weight: 25
aliases:
- /docs/v1.7/operations/talos/installation/oracle-cloud
- /docs/v1.7/talos/install/oracle-cloud
source_digest: sha256:2e0464f26a7a56ab15e8b631cdf3ec0975924955c7f2ba54681c9e234d17303f
l10n: mt
translation_review: auto-reviewed
---

## 简介

本指南介绍如何在 Oracle Cloud Infrastructure 上安装 Talos，并部署一个可用于 Cozystack 的 Kubernetes 集群。
完成本指南后，即可继续
[安装 Cozystack 本身](/docs/v1.7/getting-started/install-cozystack/)。

{{% alert color="info" %}}
本指南最初用于支持 Cozystack 团队部署开发集群。
如果在操作过程中遇到任何问题，请在 [cozystack/website](https://github.com/cozystack/website/issues) 提交 issue，
或者加入 [Cozystack 社区](https://t.me/cozystack)分享你的经验。
{{% /alert %}}

## 1. 将 Talos 镜像上传至 Oracle Cloud

第一步是使 Talos Linux 安装镜像能够在 Oracle Cloud 中作为自定义镜像使用。

1.  从[发布页面](https://github.com/cozystack/cozystack/releases/tag/{{< version-pin "cozystack_tag" >}})下载适用于 Cozystack {{< version-pin "cozystack_tag" >}} 的 Talos Linux 镜像归档文件并解压：

    ```bash
    wget https://github.com/cozystack/cozystack/releases/download/{{< version-pin "cozystack_tag" >}}/metal-amd64.raw.xz
    xz -d metal-amd64.raw.xz
    ```

    解压后将得到 `metal-amd64.raw` 文件，随后可将其上传至 OCI。

1.  按照 OCI 文档[将镜像上传至 OCI Object Storage 存储桶](https://docs.oracle.com/iaas/Content/Object/Tasks/managingobjects_topic-To_upload_objects_to_a_bucket.htm)。

1.  继续参照文档[将该镜像导入为自定义镜像](https://docs.oracle.com/en-us/iaas/Content/Compute/Tasks/importingcustomimagelinux.htm#linux)。
    请使用以下设置：

    -   **镜像类型（Image type）**：QCOW2
    -   **启动模式（Launch mode）**：Paravirtualized mode

1.  最后，获取该镜像的 [OCID](https://docs.oracle.com/en-us/iaas/Content/libraries/glossary/ocid.htm) 并保存，供后续步骤使用。

## 2. 创建基础设施

此步骤的目标是按照
[Cozystack 集群要求](/docs/v1.7/install/hardware-requirements/)准备基础设施。

你可以通过 Oracle Cloud 控制台手动完成，也可以使用 Terraform 自动化创建。

### 2.1 准备 Terraform 配置

如果选择使用 Terraform，第一步是编写配置文件。

{{% alert color="info" %}}
查看在 Oracle Cloud Infrastructure 中部署多个 Talos 节点的
[完整 Terraform 配置示例](https://github.com/cozystack/examples/tree/main/001-deploy-cozystack-oci)。
{{% /alert %}}

下面是一个精简版的 Terraform 配置示例，用于创建三台虚拟机，并分配以下私网 IP：

- `192.168.1.11`
- `192.168.1.12`
- `192.168.1.13`

这些虚拟机还将挂载一个子网为 `192.168.100.0/24` 的 VLAN 接口，用于集群内部通信。

注意引用上一步中 Talos 镜像 OCID 的部分：

```hcl
  source_details {
    source_type = "image"
    source_id   = var.talos_image_id
  }
```

完整配置示例：

```hcl
terraform {
  backend "local" {}
  required_providers {
    oci = { source = "oracle/oci", version = "~> 6.35" }
  }
}

resource "oci_core_vcn" "cozy_dev1" {
  display_name = "cozy-dev1"
  cidr_blocks = ["192.168.0.0/16"]
  compartment_id = var.compartment_id
}

resource "oci_core_network_security_group" "cozy_dev1_allow_all" {
  display_name = "allow-all"
  compartment_id = var.compartment_id
  vcn_id = oci_core_vcn.cozy_dev1.id
}

resource "oci_core_subnet" "test_subnet" {
  display_name = "cozy-dev1"
  cidr_block = "192.168.1.0/24"
  compartment_id = var.compartment_id
  vcn_id = oci_core_vcn.cozy_dev1.id
}

resource "oci_core_network_security_group_security_rule" "cozy_dev1_ingress" {
  network_security_group_id = oci_core_network_security_group.cozy_dev1_allow_all.id
  direction = "INGRESS"
  protocol = "all"
  source = "0.0.0.0/0"
  source_type = "CIDR_BLOCK"
}

resource "oci_core_network_security_group_security_rule" "cozy_dev1_egress" {
  network_security_group_id = oci_core_network_security_group.cozy_dev1_allow_all.id
  direction = "EGRESS"
  protocol = "all"
  destination = "0.0.0.0/0"
  destination_type = "CIDR_BLOCK"
}

resource "oci_core_internet_gateway" "cozy_dev1" {
  display_name = "cozy-dev1"
  compartment_id = var.compartment_id
  vcn_id = oci_core_vcn.cozy_dev1.id
}

resource "oci_core_default_route_table" "cozy_dev1_default_rt" {
  manage_default_resource_id = oci_core_vcn.cozy_dev1.default_route_table_id

  compartment_id = var.compartment_id
  display_name   = "cozy‑dev1‑default"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.cozy_dev1.id
  }
}

resource "oci_core_vlan" "cozy_dev1_vlan" {
  display_name       = "cozy-dev1-vlan"
  compartment_id     = var.compartment_id
  vcn_id             = oci_core_vcn.cozy_dev1.id

  cidr_block         = "192.168.100.0/24"
  nsg_ids = [oci_core_network_security_group.cozy_dev1_allow_all.id]
}

variable "node_private_ips" {
  type    = list(string)
  default = ["192.168.1.11", "192.168.1.12", "192.168.1.13"]
}

variable "compartment_id" {
  description = "OCID of the OCI compartment"
  type        = string
}

variable "availability_domain" {
  description = "Availability domain for the instances"
  type        = string
}

variable "talos_image_id" {
  description = "OCID of the imported Talos Linux image"
  type        = string
}

resource "oci_core_instance" "cozy_dev1_nodes" {
  count               = length(var.node_private_ips)
  display_name        = "cozy-dev1-node-${count.index + 1}"
  compartment_id      = var.compartment_id
  availability_domain = var.availability_domain
  shape               = "VM.Standard3.Flex"
  preserve_boot_volume                        = false
  preserve_data_volumes_created_at_launch     = false

  create_vnic_details {
    subnet_id   = oci_core_subnet.test_subnet.id
    nsg_ids     = [oci_core_network_security_group.cozy_dev1_allow_all.id]
    private_ip  = var.node_private_ips[count.index]
  }

  source_details {
    source_type = "image"
    source_id   = var.talos_image_id
  }

  launch_volume_attachments {
    display_name = "cozy-dev1-node${count.index + 1}-data"
    launch_create_volume_details {
      display_name       = "cozy-dev1-node${count.index + 1}-data"
      compartment_id     = var.compartment_id
      size_in_gbs        = "512"
      volume_creation_type = "ATTRIBUTES"
      vpus_per_gb        = "10"
    }
    type = "paravirtualized"
  }

  shape_config {
    memory_in_gbs = "32"
    ocpus         = "4"
  }
}

resource "oci_core_vnic_attachment" "cozy_dev1_vlan_vnic" {
  count       = length(var.node_private_ips)
  instance_id = oci_core_instance.cozy_dev1_nodes[count.index].id

  create_vnic_details {
    vlan_id = oci_core_vlan.cozy_dev1_vlan.id
  }
}
```

### 2.2 应用配置

配置就绪后，向 OCI 进行身份认证并通过 Terraform 应用配置：

```bash
oci session authenticate --region us-ashburn-1 --profile-name=DEFAULT
terraform init
terraform apply
```

执行完这些命令后，虚拟机将完成部署与配置。

请记录分配给各虚拟机的公网 IP 地址以备下一步使用。在本示例中，这些地址为：

- `1.2.3.4`
- `1.2.3.5`
- `1.2.3.6`

## 3. 配置 Talos 并初始化 Kubernetes 集群

下一步是应用配置并安装 Talos Linux。
完成此步骤有多种方式。

本指南使用 [Talm](https://github.com/cozystack/talm)，它是一款用于声明式管理 Talos Linux 的命令行工具。
Talm 内置了专为部署 Cozystack 优化的配置模板，因此我们选择使用它。

如果尚未安装 Talm，请为你的操作系统和架构[下载最新二进制文件](https://github.com/cozystack/talm/releases/latest)，
赋予其可执行权限并保存至 `/usr/local/bin/talm`：

```bash
# pick your preferred architecture from the release artifacts
wget -O talm https://github.com/cozystack/talm/releases/latest/download/talm-darwin-arm64
chmod +x talm
mv talm /usr/local/bin/talm
```

### 3.1 准备 Talm 配置

1.  创建用于存放新集群配置文件的目录：
    ```bash
    mkdir -p cozystack-cluster
    cd cozystack-cluster
    ```

1.  初始化面向 Cozystack 的 Talm 配置：

    ```bash
    talm init --preset cozystack --name mycluster
    ```

1.  传入节点的 IP 地址，为每个节点生成配置模板：

    ```bash
    # Use the node's public IP assigned by OCI
    talm template \
      --nodes 1.2.3.4 \
      --endpoints 1.2.3.4 \
      --template templates/controlplane.yaml \
      --insecure \
      > nodes/node0.yaml
    ```

    使用各自的公网 IP 为每个节点重复此操作：

    ```bash
    talm template ... > nodes/node1.yaml
    talm template ... > nodes/node2.yaml
    ```

    使用 `templates/controlplane.yaml` 表示节点将同时作为控制平面节点和工作节点运行。
    对于小型 PoC 集群，三个融合节点是首选方案。

    由于 Talm 需要从尚未初始化（因而尚无法接受认证连接）的节点读取配置数据，此时必须指定 `--insecure`（`-i`）参数。
    节点会在稍后的步骤中通过 `talm apply` 完成初始化。

    `--nodes`（`-n`）和 `--endpoints`（`-e`）参数均须填写节点的公网 IP。
    要进一步了解 Talos 节点配置与端点概念，请参阅
    [Talos 文档](https://www.talos.dev/{{< version-pin "talos_minor" >}}/learn-more/talosctl/#endpoints-and-nodes)。

1.  按需编辑节点配置文件。

    -   将 `hostname` 更新为期望的名称：

        ```yaml
        machine:
          network:
            hostname: node1
        ```

    -   在 `machine.network.interfaces` 部分添加私网接口配置，并将 `vip` 移至该配置下。
        这部分配置不会自动生成，需要手动填写：

        -    `interface`：通过匹配私网接口参数，从“Discovered interfaces”中获取。
        -    `addresses`：使用为二层网络（L2）指定的地址。

        示例：

        ```yaml
        machine:
          network:
            interfaces:
              - interface: eth0
                addresses:
                  - 1.2.3.4/29
                routes:
                  - network: 0.0.0.0/0
                    gateway: 1.2.3.1
              - interface: eth1
                addresses:
                  - 192.168.100.11/24
                vip:
                  ip: 192.168.100.10
        ```

完成以上步骤后，节点配置文件即已就绪，可以开始应用。

### 3.2 初始化 Talos 并运行 Kubernetes 集群

下一阶段是初始化 Talos 节点并引导 Kubernetes 集群。

1.  对所有节点运行 `talm apply` 以应用配置：

    ```bash
    talm apply -f nodes/node0.yaml --insecure
    talm apply -f nodes/node1.yaml --insecure
    talm apply -f nodes/node2.yaml --insecure
    ```

    节点将自动重启，并将 Talos 安装到磁盘上。
    首次对每个节点运行 `talm apply` 时，必须指定 `--insecure`（`-i`）参数。

1.  在集群的第一个节点上执行 `talm bootstrap`。例如：
    ```bash
    talm bootstrap -f nodes/node0.yaml
    ```

1.  使用 Talm 从任意控制平面节点获取 `kubeconfig`。在本示例中，三个节点均为控制平面节点：

    ```bash
    talm kubeconfig -f nodes/node0.yaml
    ```

1.  编辑 `kubeconfig`，将服务器 IP 地址设为其中一个控制平面节点的公网 IP，例如：
    ```yaml
    server: https://1.2.3.4:6443
    ```

1.  导出 `KUBECONFIG` 环境变量以使用该 kubeconfig，并检查与集群的连接：
    ```bash
    export KUBECONFIG=${PWD}/kubeconfig
    kubectl get nodes
    ```

    此时应能看到各节点可访问且处于 `NotReady` 状态，这在此阶段属于正常现象：

    ```console
    NAME    STATUS     ROLES           AGE     VERSION
    node0   NotReady   control-plane   2m21s   v1.32.0
    node1   NotReady   control-plane   1m47s   v1.32.0
    node2   NotReady   control-plane   1m43s   v1.32.0
    ```

现在你已拥有一个准备好安装 Cozystack 的 Kubernetes 集群。
请从[安装 Cozystack](/docs/v1.7/getting-started/install-cozystack/)部分开始遵循部署指南，完成剩余安装步骤。
