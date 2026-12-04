---
title: Cozystack 中的 Talos Linux
linkTitle: Talos Linux
description: 了解 Cozystack 为何采用 Talos Linux 作为 Kubernetes 集群的底座，探索其在可靠性、可扩展性与 Kubernetes 专项优化方面的优势。
weight: 30
source_digest: sha256:b14b602c47c1371fea98ca78393007fffe2accddf18abeabe9ed4527e4dd8db6
l10n: mt
translation_review: auto-reviewed
---

## 为什么 Cozystack 选择 Talos Linux

Talos Linux 是一款专为单一目标打造和优化的 Linux 发行版：运行 Kubernetes。
它是 Cozystack 集群可靠性与安全性的基石。
选择 Talos Linux 使 Cozystack 能够严格收窄技术栈，让整个系统稳如磐石。

下面看看 Cozystack 开发者为何选择 Talos 作为 Kubernetes 集群底座，以及它为 Cozystack 带来了哪些优势。

### 可靠且简洁

Talos Linux 是一个通过 API 管理的不可变操作系统。
它没有多余的可变组件，没有传统包管理器，没有常规文件系统结构，也无法运行除 Kubernetes 容器之外的任何程序。

平台基础层内置最新内核、所有必需内核模块、容器运行时以及一套类 Kubernetes 的系统交互 API。
系统更新通过将完整的 Talos 镜像“原样”整体写入硬盘来完成。

### 可扩展且可复现

Talos Linux 贯彻了基础设施即代码（Infrastructure as Code）原则。
Talos 通过外部声明式清单进行配置，这些清单可纳入 Git 进行版本控制，并复用于重新部署同一集群、扩容节点等各类运维操作。

当你找到最优配置或解决了某个运维问题后，只需在清单中修改一次，即可瞬间同步到任意数量的节点，让横向扩展变得轻而易举。
所有节点都会自动收敛至完全一致的配置，彻底消除配置漂移，并让故障排查过程具备确定性。

### 专为 Kubernetes 定制

Talos 内置了引导和维护 Kubernetes 集群的逻辑，显著降低了首次安装集群的认知负担。
它通过统一的 `talosctl` 命令集提供操作系统与 Kubernetes 本身的全生命周期管理，涵盖升级、节点替换与灾难恢复。

### 为 Cozystack 深度调优

Cozystack 提供经过精心定制的 Talos 构建版本，预装了存储、网络和可观测性技术栈所需的全部扩展与内核模块，使集群一经启动即具备生产就绪能力。
