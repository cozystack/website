---
title: VPC 与子网
linkTitle: VPC 与子网
description: 如何使用 VPC 和子网
weight: 20
source_digest: sha256:65432aa91c6ece75052bcd7072f0b33505b2c25a073dc47c0538ab61aa9b46c9
l10n: mt
translation_review: auto-reviewed
---

## 将工作负载接入子网

创建包含若干子网的 VPC 后，即可将工作负载接入这些子网。
目前仅虚拟机支持挂载子网。

### 1. 获取子网 ID

首先，需要确认各个子网的 ID。子网 ID 会根据你在创建时指定的资源名称自动生成。
你可以在 VPC 的 **Details** 标签页中查看。

![VPC 子网](vpc-subnets.png)

### 2. 在创建资源时指定子网 ID

创建虚拟机时，在资源设置的 **Subnets** 栏中填写子网 ID。

![虚拟机子网](vm-subnets.png)

每个子网都会作为一块辅助网络接口挂载到虚拟机。
对于部分客户机操作系统发行版，你需要在虚拟机的 user-data 中添加相应的网络接口配置。
你也可以手动启用这些辅助网卡，并通过 DHCP 获取 IP 地址。
