---
title: Cozystack 平台技术栈
linkTitle: 平台技术栈
description: Cozystack 平台技术栈中的全部开源组件：网络、存储、可观测性、数据库与托管服务，附带许可证与技术说明。
weight: 15
source_digest: sha256:56d5cc2b0c768dcdd5a1741fe4cf7811da072a062437ed9125872fefd0340780
l10n: mt
translation_review: auto-reviewed
---

Cozystack 完全由开源组件构建，从操作系统逐层向上延伸至面向用户的托管服务。
本页介绍各个组件在平台中的作用及其上游许可证。

## 概述

![Cozystack 架构分层](cozystack-layers.png)

各组件按其在平台技术栈中的角色分组展示。
由 Cozystack 维护的 chart、CRD、控制器和应用 API 均采用 **Apache-2.0** 许可证，下文不再逐一列出。

## 操作系统与 Kubernetes 运行时

{{< oss-cards >}}
{{< oss-card name="Talos Linux" logo="talos" license="MPL-2.0" source="https://github.com/siderolabs/talos/blob/main/LICENSE" description="专为 Kubernetes 节点打造的不可变 Linux 发行版。移除 shell、SSH 与可变文件系统层，最大限度缩减攻击面。" >}}
{{< oss-card name="Kubernetes" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/kubernetes/blob/master/LICENSE" description="管理所有 Cozystack 工作负载的容器编排平台。管理集群与租户集群均运行在 Kubernetes 之上。" >}}
{{< /oss-cards >}}

## 集群置备与虚拟化

{{< oss-cards >}}
{{< oss-card name="Kamaji" logo="kamaji" license="Apache-2.0" source="https://github.com/clastix/kamaji/blob/master/LICENSE" description="将租户 Kubernetes 控制平面以 Pod 形式部署在管理集群中，无需专用控制平面虚拟机即可实现多租户。" >}}
{{< oss-card name="Cluster API" logo="clusterapi" license="Apache-2.0" source="https://github.com/kubernetes-sigs/cluster-api/blob/main/LICENSE" description="通过 Kamaji 和 KubeVirt provider 实现声明式集群生命周期管理，保障租户集群置备与升级的一致性和可复现性。" >}}
{{< oss-card name="KubeVirt" logo="kubevirt" license="Apache-2.0" source="https://github.com/kubevirt/kubevirt/blob/main/LICENSE" description="以原生 Kubernetes 工作负载形式管理虚拟机，通过 CDI 磁盘管理驱动 Cozystack 虚拟机服务与租户集群工作节点。" >}}
{{< /oss-cards >}}

## 网络

{{< oss-cards >}}
{{< oss-card name="Cilium" logo="cilium" license="Apache-2.0" source="https://github.com/cilium/cilium/blob/main/LICENSE" description="基于 eBPF 的 CNI，负责 Pod 网络与 NetworkPolicy 策略执行，与 Kube-OVN 协同提供高吞吐、低延迟的数据包处理。" >}}
{{< oss-card name="Kube-OVN" logo="kubeovn" license="Apache-2.0" source="https://github.com/cozystack/kubeovn-chart/blob/main/LICENSE" description="基于 OVN 和 Open vSwitch 技术的虚拟网络方案，提供 VPC 隔离、浮动 IP 以及租户网络分段能力。" >}}
{{< oss-card name="Multus CNI" logo="multus" license="Apache-2.0" source="https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/LICENSE" description="允许 Pod 同时挂载多个网络接口的元 CNI 插件，用于将 KubeVirt 虚拟机连接到附加物理接口或 VLAN 接口。" >}}
{{< oss-card name="MetalLB" logo="metallb" license="Apache-2.0" source="https://github.com/metallb/metallb/blob/main/LICENSE" description="面向裸金属环境的负载均衡器，通过 ARP/NDP 或 BGP 为 Kubernetes Service 分配外部 IP，是平台与租户服务的默认负载均衡方案。" >}}
{{< oss-card name="ingress-nginx" logo="nginx" license="Apache-2.0" source="https://github.com/kubernetes/ingress-nginx/blob/main/LICENSE" description="基于 NGINX 的 Ingress 控制器，支持 HTTP/HTTPS 路由与 TLS 终止，是管理集群和租户集群的默认 Ingress 控制器。" >}}
{{< oss-card name="Gateway API CRDs" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/gateway-api/blob/main/LICENSE" description="面向角色的四层/七层路由标准 Kubernetes Gateway API CRD，配合兼容网关控制器实现现代化流量管理。" >}}
{{< oss-card name="CoreDNS" logo="coredns" license="Apache-2.0" source="https://github.com/coredns/coredns/blob/master/LICENSE" description="用于服务发现和内部域名解析的集群 DNS 服务器，为所有 Pod 到服务的访问解析 cluster.local 域名。" >}}
{{< oss-card name="ExternalDNS" logo="externaldns" license="Apache-2.0" source="https://github.com/kubernetes-sigs/external-dns/blob/master/LICENSE.md" description="自动将 Kubernetes Service 和 Ingress 资源同步至外部 DNS 服务商，省去平台与租户端点的手动 DNS 记录管理。" >}}
{{< oss-card name="Kilo" logo="kilo" license="Apache-2.0" source="https://github.com/squat/kilo/blob/main/LICENSE" description="基于 WireGuard 的网格网络，适用于跨地理区域部署的集群，通过加密隧道实现无缝的跨站点 Pod 互通。" >}}
{{< oss-card name="Hetzner RobotLB" logo="hetzner" license="MIT" source="https://github.com/Intreecom/robotlb/blob/master/LICENSE" description="通过 Robot API 对接 Hetzner 独立服务器的负载均衡控制器，无需 Hetzner Cloud 即可在裸金属上支持 LoadBalancer 类型 Service。" >}}
{{< /oss-cards >}}

## 存储与备份

{{< oss-cards >}}
{{< oss-card name="LINSTOR / Piraeus" logo="linstor" license="GPL-3.0; Apache-2.0" source="https://github.com/piraeusdatastore/piraeus-operator/blob/v2/LICENSE" description="由 LINSTOR 管理的基于 DRBD 的副本复制块存储，为虚拟机磁盘和数据库置备支持同步复制的持久卷。" >}}
{{< oss-card name="SeaweedFS" logo="seaweedfs" license="Apache-2.0" source="https://github.com/seaweedfs/seaweedfs/blob/master/LICENSE" description="支撑托管存储桶服务的分布式对象存储，兼容 S3 协议，具备 O(1) 磁盘读取性能且无需依赖集群文件系统。" >}}
{{< oss-card name="Velero" logo="velero" license="Apache-2.0" source="https://github.com/velero-io/velero/blob/main/LICENSE" description="面向 Kubernetes 集群和持久卷的备份与恢复工具，可将备份数据保存至兼容 S3 的对象存储中实现异地留存。" >}}
{{< oss-card name="CSI Driver NFS" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-csi/csi-driver-nfs/blob/master/LICENSE" description="将 NFS 共享挂载为持久卷的 CSI 驱动，支持多 Pod 共享存储场景所需的 ReadWriteMany 访问模式。" >}}
{{< oss-card name="CSI Snapshot Controller" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-csi/external-snapshotter/blob/master/LICENSE" description="统一管理所有 CSI 驱动的 VolumeSnapshot 生命周期，为时间点存储快照与克隆工作流提供一致的 API。" >}}
{{< oss-card name="Container Object Storage Interface" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/container-object-storage-interface/blob/main/LICENSE" description="用于置备 S3 兼容对象存储桶的 Kubernetes 原生 API，用于为托管存储桶服务置备 SeaweedFS 存储桶。" >}}
{{< oss-card name="S3 Manager" license="Apache-2.0" source="https://github.com/cloudlena/s3manager/blob/main/LICENSE" description="面向 S3 兼容对象存储的轻量级 Web UI，随托管存储桶服务打包提供存储桶浏览和文件管理功能。" >}}
{{< /oss-cards >}}

## GitOps 与平台自动化

{{< oss-cards >}}
{{< oss-card name="Flux" logo="fluxcd" license="Apache-2.0; AGPL-3.0" source="https://github.com/fluxcd/flux2/blob/main/LICENSE" description="通过 Helm release 和 Kustomization 调谐集群状态的 GitOps 引擎。ControlPlane Flux Operator 采用 AGPL-3.0，上游控制器采用 Apache-2.0。" >}}
{{< oss-card name="Aenix etcd Operator" logo="etcd" license="Apache-2.0" source="https://github.com/aenix-io/etcd-operator/blob/main/LICENSE" description="为租户 Kubernetes 控制平面管理专用 etcd 集群，通过 Kubernetes 调谐循环处理成员生命周期、扩缩容与备份恢复。" >}}
{{< oss-card name="cert-manager" logo="cert-manager" license="Apache-2.0" source="https://github.com/cert-manager/cert-manager/blob/master/LICENSE" description="自动化 TLS 证书的签发、续期与轮换，支持集成 ACME、内部 PKI（OpenBao）和自签名签发者。" >}}
{{< oss-card name="External Secrets Operator" logo="external-secrets" license="Apache-2.0" source="https://github.com/external-secrets/external-secrets/blob/main/LICENSE" description="将外部 KMS（Vault、OpenBao、AWS、GCP）中的凭据同步至 Kubernetes Secret，实现无需将密文存入 Git 的 GitOps 凭据管理。" >}}
{{< oss-card name="SAP ClusterSecret Operator" logo="sap" license="Apache-2.0" source="https://github.com/SAP/clustersecret-operator/blob/main/LICENSE" description="跨命名空间复制 Kubernetes Secret 并保持副本同步，用于将平台级凭据分发至各租户命名空间。" >}}
{{< oss-card name="Stakater Reloader" logo="reloader" license="Apache-2.0" source="https://github.com/stakater/Reloader/blob/master/LICENSE" description="在 ConfigMap 或 Secret 变更时自动触发滚动重启，确保 Deployment 和 StatefulSet 无需人工介入即可加载最新配置。" >}}
{{< oss-card name="Tinkerbell Smee" logo="tinkerbell" license="Apache-2.0" source="https://github.com/tinkerbell/smee/blob/main/LICENSE" description="面向裸金属节点置备的 iPXE 引导与 DHCP 服务器，提供引导脚本以在物理硬件上自动化部署 Talos Linux。" >}}
{{< oss-card name="Telepresence" logo="telepresence" license="Apache-2.0" source="https://github.com/telepresenceio/telepresence/blob/release/v2/LICENSE" description="在本地开发机与远程 Kubernetes 集群之间代理流量，支持在本地调试的同时直接访问远程集群中的实时服务。" >}}
{{< /oss-cards >}}

## 可观测性

{{< oss-cards >}}
{{< oss-card name="VictoriaMetrics Operator" logo="victoriametrics" license="Apache-2.0" source="https://github.com/VictoriaMetrics/operator/blob/master/LICENSE" description="兼容 Prometheus 的指标存储与查询引擎，在大规模场景下比 Prometheus 更节省内存，并为 Grafana 提供兼容 PromQL 的 API。" >}}
{{< oss-card name="Grafana Operator" logo="grafana" license="Apache-2.0" source="https://github.com/grafana/grafana-operator/blob/master/LICENSE" description="以 Kubernetes CRD 形式管理 Grafana 实例、仪表板和数据源，为平台运维人员和租户提供统一的可观测性界面。" >}}
{{< oss-card name="Fluent Bit" logo="fluent-bit" license="Apache-2.0" source="https://github.com/fluent/fluent-bit/blob/master/LICENSE" description="以 DaemonSet 形式运行在每个节点上的轻量级日志转发器，以极低的 CPU 和内存开销采集平台与租户工作负载日志。" >}}
{{< oss-card name="kube-state-metrics" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/kube-state-metrics/blob/main/LICENSE" description="生成描述 Kubernetes 对象状态（Deployment、Pod、Node、PVC）的 Prometheus 格式指标，向 VictoriaMetrics 输送集群健康数据。" >}}
{{< oss-card name="node-exporter" logo="prometheus" license="Apache-2.0" source="https://github.com/prometheus/node_exporter/blob/master/LICENSE" description="以 DaemonSet 形式从每个节点导出系统和硬件指标（CPU、内存、磁盘、网络），向 VictoriaMetrics 提供宿主机遥测数据。" >}}
{{< oss-card name="Prometheus Operator CRDs" logo="prometheus" license="Apache-2.0" source="https://github.com/prometheus-community/helm-charts/blob/main/LICENSE" description="供 VictoriaMetrics 消费的 ServiceMonitor、PodMonitor 和 PrometheusRule 资源 CRD，提供厂商中立的监控目标 API。" >}}
{{< oss-card name="Metrics Server" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/metrics-server/blob/master/LICENSE" description="为 HPA 和 kubectl top 提供 Resource Metrics API，汇总各集群节点上 kubelet 上报的 CPU 与内存用量。" >}}
{{< oss-card name="Goldpinger" logo="goldpinger" license="Apache-2.0" source="https://github.com/bloomberg/goldpinger/blob/master/LICENSE" description="以 DaemonSet 形式部署的 Pod 间连通性探测工具，通过指标和实时可视化界面暴露节点间网络分区故障。" >}}
{{< /oss-cards >}}

## 自动扩缩容与资源管理

{{< oss-cards >}}
{{< oss-card name="Vertical Pod Autoscaler" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/autoscaler/blob/master/LICENSE" description="根据观测用量自动调整 Pod 的 CPU 和内存请求值，省去平台与租户工作负载的手动资源调优（chart 许可证：MIT）。" >}}
{{< oss-card name="Cluster Autoscaler" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/autoscaler/blob/master/LICENSE" description="根据处于 Pending 状态的 Pod 或低利用率节点自动扩缩节点池，实现租户 Kubernetes 集群的高性价比弹性伸缩。" >}}
{{< /oss-cards >}}

## GPU 与加速器

{{< oss-cards >}}
{{< oss-card name="NVIDIA GPU Operator" logo="nvidia" license="Apache-2.0" source="https://github.com/NVIDIA/gpu-operator/blob/main/LICENSE" description="管理 Kubernetes 节点上 NVIDIA GPU 驱动、设备插件和运行时的完整生命周期，无需逐节点手动配置即可支持 AI/ML 与 LLM 推理工作负载。" >}}
{{< oss-card name="HAMi" logo="hami" license="Apache-2.0" source="https://github.com/Project-HAMi/HAMi/blob/master/LICENSE" description="面向 Kubernetes 的 GPU 共享与细粒度调度方案，允许多个工作负载共享同一张 GPU，大幅提升 LLM 推理平台的利用率。" >}}
{{< /oss-cards >}}

## 身份认证、镜像仓库与凭据管理

{{< oss-cards >}}
{{< oss-card name="Keycloak" logo="keycloak" license="Apache-2.0" source="https://github.com/keycloak/keycloak/blob/main/LICENSE.txt" description="用于平台 SSO 的 OIDC 和 SAML 身份提供方，通过基于角色的访问控制保护平台 API、Grafana、Harbor 及租户服务。" >}}
{{< oss-card name="Harbor" logo="harbor" license="Apache-2.0" source="https://github.com/goharbor/harbor/blob/main/LICENSE" description="CNCF 毕业的容器镜像和 Helm chart OCI 镜像仓库，提供 RBAC、漏洞扫描、内容信任签名和仓库复制能力。" >}}
{{< oss-card name="OpenBao" logo="openbao" license="MPL-2.0" source="https://github.com/openbao/openbao/blob/main/LICENSE" description="用于动态凭据、PKI 管理和加密凭据存储的开源 Vault 分支，支持 Kubernetes 和 OIDC 认证后端。" >}}
{{< /oss-cards >}}

## 托管数据库运行时

{{< oss-cards >}}
{{< oss-card name="PostgreSQL" logo="postgresql" license="PostgreSQL License" source="https://www.postgresql.org/about/licence/" description="通过 CloudNativePG 管理的副本复制关系型数据库，支持自动故障转移、基于 Barman 的定时备份以及连接池。" >}}
{{< oss-card name="MariaDB Server" logo="mariadb" license="GPL-2.0" source="https://github.com/MariaDB/server/blob/main/COPYING" description="通过 mariadb-operator 管理的兼容 MySQL 的副本复制数据库，支持 Galera 多主复制和基于 Restic 的定时备份。" >}}
{{< oss-card name="MongoDB (Percona Server)" logo="mongodb" license="SSPL-1.0" source="https://github.com/percona/percona-server-mongodb/blob/master/LICENSE-Community.txt" description="通过 Percona Operator 部署的文档型 NoSQL 数据库，支持副本集、分片集群及 Percona 自动化备份。" >}}
{{< oss-card name="ClickHouse" logo="clickhouse" license="Apache-2.0" source="https://github.com/ClickHouse/ClickHouse/blob/master/LICENSE" description="专为实时分析优化的列式数据库管理系统，通过 Altinity ClickHouse Operator 部署多分片分布式集群。" >}}
{{< oss-card name="OpenSearch" logo="opensearch" license="Apache-2.0" source="https://github.com/opensearch-project/OpenSearch/blob/main/LICENSE.txt" description="通过 opensearch-k8s-operator 管理的搜索与分析引擎，提供全文检索、日志聚合和兼容 Elasticsearch 的查询 API。" >}}
{{< oss-card name="Qdrant" logo="qdrant" license="Apache-2.0" source="https://github.com/qdrant/qdrant/blob/master/LICENSE" description="面向相似性检索和 AI 工作负载的高性能向量数据库，支持面向推荐系统与语义检索的稠密和稀疏向量嵌入。" >}}
{{< oss-card name="FoundationDB" logo="foundationdb" license="Apache-2.0" source="https://github.com/apple/foundationdb/blob/main/LICENSE" description="由 FoundationDB Kubernetes Operator 管理、跨集群提供强 ACID 保证的分布式数据库，专为大规模高可靠场景设计。" >}}
{{< oss-card name="Redis" logo="redis" license="RSALv2 or SSPLv1 (7.x) / AGPLv3 (8.x)" source="https://redis.io/legal/licenses/" description="通过 Spotahome Redis Operator 以高可用 Sentinel 集群形式部署的内存键值存储，支持 Redis 7.4 和 Redis 8 缓存及发布订阅场景。" >}}
{{< /oss-cards >}}

## 托管消息队列与缓存运行时

{{< oss-cards >}}
{{< oss-card name="Apache Kafka" logo="kafka" license="Apache-2.0" source="https://github.com/apache/kafka/blob/trunk/LICENSE" description="通过 Strimzi Kafka Operator 管理的分布式事件流平台，提供可配置副本数的多 broker 集群以支撑事件驱动架构。" >}}
{{< oss-card name="NATS" logo="nats" license="Apache-2.0" source="https://github.com/nats-io/nats-server/blob/main/LICENSE" description="通过官方 Helm chart 部署的轻量级发布订阅与请求响应消息系统，为微服务和物联网提供低延迟、极低开销的消息通信。" >}}
{{< oss-card name="RabbitMQ" logo="rabbitmq" license="MPL-2.0; Apache-2.0 for some files" source="https://github.com/rabbitmq/rabbitmq-server/blob/main/LICENSE" description="通过 RabbitMQ Cluster Operator 管理的 AMQP 消息代理，支持具备仲裁队列以及 fanout、topic、direct 路由的高可用集群。" >}}
{{< /oss-cards >}}

## 托管网络服务

{{< oss-cards >}}
{{< oss-card name="HAProxy" logo="haproxy" license="GPL-2.0 with exceptions" source="https://github.com/haproxy/haproxy/blob/master/LICENSE" description="驱动托管 TCP 负载均衡器的企业级 TCP/HTTP 负载均衡器，提供主动健康检查与高吞吐连接处理能力。" >}}
{{< oss-card name="Outline Server (Shadowsocks)" logo="outline" license="Apache-2.0" source="https://github.com/OutlineFoundation/outline-server/blob/master/LICENSE" description="由 Google Jigsaw 团队开发的基于 Shadowsocks 的 VPN 后端，采用对称加密管理 Shadowsocks 实例以抵御 DPI 流量分析。" >}}
{{< /oss-cards >}}
