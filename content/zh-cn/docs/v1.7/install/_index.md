---
title: Cozystack 部署指南：从基础设施到就绪集群
linkTitle: 部署 Cozystack
description: 了解如何使用 Talos Linux 和 Kubernetes 部署 Cozystack 集群。本指南涵盖安装、配置以及构建可靠且安全的 Cozystack 部署的最佳实践。
weight: 30
aliases:
- /docs/v1.7/talos
- /docs/v1.7/operations/talos
source_digest: sha256:8faa4c41e7b068fe7c429a7c71dc930fd74a7d8022836a54f4d618e2c3670f65
l10n: mt
translation_review: auto-reviewed
---

## Cozystack 教程

如果你是第一次安装 Cozystack，建议先[浏览 Cozystack 教程](/docs/v1.7/getting-started/)。
该教程展示了快速搭建概念验证（PoC）Cozystack 集群的最短路径。

## 通用安装路径

在裸金属服务器或虚拟机上安装 Cozystack 包含三个连续步骤。
每个步骤均提供多种方案；我们在给出推荐方案的同时，也提供了备选方案，以使安装过程更加灵活：

1.  在运行 Linux 或未安装操作系统的裸金属服务器或虚拟机上[安装 Talos Linux](/docs/v1.7/install/talos/)。
1.  在 Talos Linux 上[安装并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/)。
1.  在 Kubernetes 集群上[安装并配置 Cozystack](/docs/v1.7/install/cozystack/)。

## 离线环境

Cozystack 可安装在无法直接访问互联网的隔离环境中。
此类安装的关键区别在于使用镜像代理仓库：

1.  在运行 Linux 或未安装操作系统的裸金属服务器或虚拟机上[安装 Talos Linux](/docs/v1.7/install/talos/)。
1.  [为离线环境配置 Talos 节点并引导 Kubernetes 集群](/docs/v1.7/install/kubernetes/air-gapped/)。
1.  在 Kubernetes 集群上[安装并配置 Cozystack](/docs/v1.7/install/cozystack/)。

## 使用 Ansible 自动化安装

对于通用 Linux 部署（Ubuntu、Debian、RHEL、Rocky、openSUSE），[Ansible 集合](/docs/v1.7/install/ansible/)可自动化完成整个流程：操作系统准备、k3s 集群引导和 Cozystack 安装。

## 云服务商专用安装

我们为特定云服务商提供了专用指南，涵盖从准备基础设施到安装和配置 Cozystack 的全部步骤。
如果你的环境属于以下云服务商，建议使用相应指南：

- [Hetzner](/docs/v1.7/install/providers/hetzner/)
- [Oracle Cloud Infrastructure（OCI）](/docs/v1.7/install/providers/oracle-cloud/)
- [Servers.com](/docs/v1.7/install/providers/servers-com/)


## 升级与部署后配置

完成集群部署后，前往[集群管理](/docs/v1.7/operations/)章节执行后续操作：

- [配置 OIDC](/docs/v1.7/operations/oidc/)
- [在多数据中心环境中部署 Cozystack](/docs/v1.7/operations/stretched/)
- [升级 Cozystack](/docs/v1.7/operations/cluster/upgrade/)
