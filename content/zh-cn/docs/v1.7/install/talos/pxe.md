---
title: 使用 PXE 安装 Talos Linux
linkTitle: PXE
description: 如何使用运行在 Docker 容器中的临时 DHCP 和 PXE 服务器安装 Talos Linux。
weight: 15
aliases:
- /docs/v1.7/talos/installation/pxe
- /docs/v1.7/talos/install/pxe
- /docs/v1.7/operations/talos/installation/pxe
source_digest: sha256:c4640497be847dda7b237223ac2f3384c17f1d83ff27ab34a0be08845b8830da
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何使用运行在 Docker 容器中的临时 DHCP 和 PXE 服务器，
在裸金属服务器或虚拟机上安装 Talos Linux。
这种方式需要一台额外的管理机，但可以同时在多台主机上进行安装。

注意，Cozystack 提供自主构建的 Talos 镜像，这些镜像均经过测试，并针对运行 Cozystack 集群进行了优化。

## 依赖项

使用此方式安装 Talos 时，管理主机需要安装以下依赖：

- `docker`
- `kubectl`

## 基础设施概览

![Cozystack 部署架构](/img/cozystack-deployment.png)

## 安装步骤

使用预构建的 Cozystack 专用 Talos 镜像启动 matchbox：

```bash
sudo docker run --name=matchbox -d --net=host ghcr.io/cozystack/cozystack/matchbox:v0.30.0 \
  -address=:8080 \
  -log-level=debug
```

启动 DHCP 服务器：
```bash
sudo docker run --name=dnsmasq -d --cap-add=NET_ADMIN --net=host quay.io/poseidon/dnsmasq:v0.5.0-32-g4327d60-amd64 \
  -d -q -p0 \
  --dhcp-range=192.168.100.3,192.168.100.199 \
  --dhcp-option=option:router,192.168.100.1 \
  --enable-tftp \
  --tftp-root=/var/lib/tftpboot \
  --dhcp-match=set:bios,option:client-arch,0 \
  --dhcp-boot=tag:bios,undionly.kpxe \
  --dhcp-match=set:efi32,option:client-arch,6 \
  --dhcp-boot=tag:efi32,ipxe.efi \
  --dhcp-match=set:efibc,option:client-arch,7 \
  --dhcp-boot=tag:efibc,ipxe.efi \
  --dhcp-match=set:efi64,option:client-arch,9 \
  --dhcp-boot=tag:efi64,ipxe.efi \
  --dhcp-userclass=set:ipxe,iPXE \
  --dhcp-boot=tag:ipxe,http://192.168.100.254:8080/boot.ipxe \
  --log-queries \
  --log-dhcp
```

如需离线（air-gapped）安装，请添加 NTP 和 DNS 服务器参数：
```bash
  --dhcp-option=option:ntp-server,10.100.1.1 \
  --dhcp-option=option:dns-server,10.100.25.253,10.100.25.254 \
```

其中：
- `192.168.100.3,192.168.100.199` 为用于分配的 IP 地址范围
- `192.168.100.1` 为你的网关地址
- `192.168.100.254` 为你的管理服务器地址

检查容器状态：

```
docker ps
```

示例输出：

```console
CONTAINER ID   IMAGE                                               COMMAND                  CREATED          STATUS          PORTS     NAMES
06115f09e689   quay.io/poseidon/dnsmasq:v0.5.0-32-g4327d60-amd64   "/usr/sbin/dnsmasq -…"   47 seconds ago   Up 46 seconds             dnsmasq
6bf638f0808e   ghcr.io/cozystack/cozystack/matchbox:v0.30.0        "/matchbox -address=…"   3 minutes ago    Up 3 minutes              matchbox
```

启动你的服务器。
现在它们应会自动从 PXE 服务器引导。

## 后续步骤

安装完 Talos 后，请继续[安装并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。
