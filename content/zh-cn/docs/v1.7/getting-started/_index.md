---
title: Cozystack 快速开始：从零部署私有云
linkTitle: 快速开始
description: 迈出第一步，运行家庭实验室，使用 Cozystack 构建概念验证（PoC）。
weight: 10
aliases:
- /docs/v1.7/get-started
source_digest: sha256:057d07d85fe0fe62f47a42b256a64fcb83c9ec7bd75120d11d97869be2b6f12e
l10n: mt
translation_review: auto-reviewed
---

本教程将指导你完成首次 Cozystack 集群部署。
在此过程中，你将了解核心概念，学习通过控制面板和 CLI 使用 Cozystack，
并搭建出一个可运行的概念验证环境。

本教程分为若干步骤。
开始下一步之前，请确保已完成当前步骤：

| 步骤                                                                              | 说明                                                                                                                    |
|-----------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------|
| [前置要求：准备基础设施与工具](/docs/v1.7/getting-started/requirements/)      | 在开始本教程之前，先准备好基础设施并在本机安装所需的 CLI 工具。                            |
| 1. [安装 Talos Linux](/docs/v1.7/getting-started/install-talos/)                             | 使用 [`boot-to-talos`][btt]（最简便的安装方式）安装 Cozystack 专用的 Talos Linux 发行版。 |
| 2. [安装并引导 Kubernetes 集群](/docs/v1.7/getting-started/install-kubernetes/) | 使用专为 Cozystack 打造的 Talos 配置管理工具 [Talm][talm] 引导 Kubernetes 集群。                 |
| 3. [安装并配置 Cozystack](/docs/v1.7/getting-started/install-cozystack/)             | 安装 Cozystack、获取管理员访问权限、执行基础配置，并访问 Cozystack 控制面板。                 |
| 4. [为用户和团队创建租户](/docs/v1.7/getting-started/create-tenant/)             | 创建用户租户（Cozystack 中 RBAC 的基础），并通过控制面板和 Cozystack API 访问该租户。               |
| 5. [部署托管应用](/docs/v1.7/getting-started/deploy-app/)                        | 开始使用 Cozystack：部署虚拟机、托管应用以及租户 Kubernetes 集群。                         |

[btt]: https://github.com/cozystack/boot-to-talos
[talm]: https://github.com/cozystack/talm
