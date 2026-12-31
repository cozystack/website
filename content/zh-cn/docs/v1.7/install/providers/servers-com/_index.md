---
title: 在 Servers.com 上安装 Cozystack
linkTitle: Servers.com
description: 在 Servers.com 基础设施中安装 Cozystack。
weight: 40
aliases:
- /docs/v1.7/operations/talos/installation/servers_com
- /docs/v1.7/talos/installation/servers_com
- /docs/v1.7/talos/install/servers_com
source_digest: sha256:1ebb45487ebdbc540ea1cca5ba42bc33c4fa20289ef8079c72ccc68d63a23faf
l10n: mt
translation_review: auto-reviewed
---

## 安装前准备

### 1. 网络

1.  **配置二层网络（L2）**

    1.  进入 **Networks > L2 Segment**，点击 **Add Segment**。

        ![L2 网段](img/l2_segments1.png)

        ![L2 网段](img/l2_segments2.png)

        ![L2 网段](img/l2_segments3.png)

        首先选择 **Private**，选择区域，添加服务器，指定名称并保存。

    1.  将类型设置为 **Native**。
        对 **Public** 执行相同操作。

        ![类型设置](img/type_native.png)

### 2. 访问凭据

1.  创建用于访问服务器的 SSH 密钥。

1.  进入 **Identity and Access > SSH and Keys**。

    ![SSH 密钥](img/ssh_gpg_keys1.png)

1.  创建新密钥或添加你自己的密钥。

    ![SSH 密钥](img/ssh_gpg_keys2.png)
    ![SSH 密钥](img/ssh_gpg_keys3.png)

## 准备操作系统

### 1. 安装操作系统与远程访问

{{% alert color="warning" %}}
⚠️ 在救援模式下仅公网可用，无法访问私有 L2 网络。
安装 Talos 时请使用常规操作系统（例如 Ubuntu），不要使用救援模式。
{{% /alert %}}

1.  在 Servers.com 控制面板中为服务器安装 Ubuntu（例如通过 **Dedicated Servers > Server Details > OS install**），并确保已勾选你的 SSH 密钥。

1.  安装完成后，使用服务器的外部 IP（**Details** > **Public IP**）通过 SSH 连接。

    ![公网 IP](img/public_ip.png)

### 2. 使用 boot-to-talos 安装 Talos

我们将使用 [`boot-to-talos`](https://github.com/cozystack/boot-to-talos) 工具，从已安装的 Ubuntu 引导进入 Talos。
随后在应用 Talm 配置时，Talos 将被安装到磁盘上。
请在每台服务器上执行以下步骤。

1.  查看块设备信息，确定稍后用于安装 Talos 的磁盘（例如 `/dev/sda`）。

    ```console
    # lsblk
    NAME    MAJ:MIN   RM   SIZE     RO   TYPE   MOUNTPOINTS
    sda     259:4     0    476.9G   0    disk
    sdb     259:0     0    476.9G   0    disk
    ```

1.  下载并安装 `boot-to-talos`：

    ```bash
    curl -sSL https://github.com/cozystack/boot-to-talos/raw/refs/heads/main/hack/install.sh | sudo sh -s
    ```

    安装完成后，验证二进制文件是否可用：

    ```bash
    boot-to-talos -h
    ```

1.  运行安装程序：

    ```bash
    sudo boot-to-talos
    ```

    根据提示输入：

    -   选择模式 `1. boot`。
    -   确认或更改 Talos 安装镜像（默认的 Cozystack 镜像即可适用）。
    -   提供与公网接口（`bond0`）和默认网关相匹配的网络设置。

    该工具将下载 Talos 安装镜像，并在不修改磁盘的情况下（通过 kexec 机制）将节点引导进入 Talos Linux。

    如需全自动安装，可使用非交互模式：

    ```bash
    sudo boot-to-talos -yes
    ```

### 3. 引导进入 Talos

`boot-to-talos` 执行完毕后，服务器将自动重启并进入维护模式的 Talos Linux。
对所有服务器重复相同操作，随后使用 Talm 进行配置。

## Talos 配置

使用 [Talm](https://github.com/cozystack/talm) 应用配置并将 Talos Linux 安装至磁盘。

1. [下载最新的 Talm 二进制文件](https://github.com/cozystack/talm/releases/latest)并保存至 `/usr/local/bin/talm`

1. 赋予其可执行权限：

   ```bash
   chmod +x /usr/local/bin/talm
   ```

### 使用 Talm 安装

1. 为新集群创建目录：

   ```bash
   mkdir -p cozystack-cluster
   cd cozystack-cluster
   ```

1. 运行以下命令初始化适用于 Cozystack 的 Talm 配置：

   ```bash
   talm init --preset cozystack --name mycluster
   ```

   初始化完成后，使用以下命令生成配置模板：

   ```bash
   talm -n 1.2.3.4 -e 1.2.3.4 template -t templates/controlplane.yaml -i > nodes/nodeN.yaml
   ```

1. 按需编辑节点配置文件：

   1.  将 `hostname` 更新为期望的名称。
       ```yaml
       machine:
         network:
           hostname: node1
       ```

   1.  将 `nameservers` 更新为公共 DNS 服务器，因为从私有网络无法访问 Servers.com 的内部 DNS。
       ```yaml
       machine:
         network:
           nameservers:
             - 8.8.8.8
             - 1.1.1.1
       ```

   1.  添加私有接口配置，并将 `vip` 移至该部分。这部分配置不会自动生成：
       -   `interface`：通过匹配提供商邮件中给出的私有接口 MAC 地址，从“Discovered interfaces”中获取
           （在两个接口中选择带有上行链路的那一个）。
       -   `addresses`：使用为二层网络（L2）指定的地址。

       ```yaml
       machine:
         network:
           interfaces:
             - interface: bond0
               addresses:
                 - 1.2.3.4/29
               routes:
                 - network: 0.0.0.0/0
                   gateway: 1.2.3.1
               bond:
                 interfaces:
                   - enp1s0f1
                   - enp3s0f1
                 mode: 802.3ad
                 xmitHashPolicy: layer3+4
                 lacpRate: slow
                 miimon: 100
             - interface: bond1
               addresses:
                 - 192.168.102.11/23
               bond:
                 interfaces:
                   - enp1s0f0
                   - enp3s0f0
                 mode: 802.3ad
                 xmitHashPolicy: layer3+4
                 lacpRate: slow
                 miimon: 100
               vip:
                 ip: 192.168.102.10
       ```

**执行步骤：**

1.   对所有节点运行 `talm apply -f nodeN.yml` 以应用配置。节点将重启，Talos 会被安装到磁盘上。

1.   在每个节点上执行 `talm get systemdisk -f nodeN.yml`，确认 Talos 已安装至磁盘。输出应类似如下内容：
     ```yaml
     NODE      NAMESPACE   TYPE         ID            VERSION   DISK
     1.2.3.4   runtime     SystemDisk   system-disk   1         sda
     ```

     如果输出为空，说明 Talos 仍在内存中运行，尚未安装到磁盘上。
1.   在集群的第一个节点上执行引导命令，例如：
     ```bash
     talm bootstrap -f nodes/node1.yml
     ```

1.   从第一个节点获取 `kubeconfig`，例如：
     ```bash
     talm kubeconfig -f nodes/node1.yml
     ```

1.   编辑 `kubeconfig`，将 IP 地址设为其中一个控制平面节点的地址，例如：
     ```yaml
     server: https://1.2.3.4:6443
     ```

1.   导出环境变量以使用该 kubeconfig，并检查与 Kubernetes 的连接：
     ```bash
     export KUBECONFIG=${PWD}/kubeconfig
     kubectl get nodes
     ```

现在请按照**快速开始**指南，从[**安装 Cozystack**](/docs/v1.7/getting-started/install-cozystack/)部分继续完成安装。
