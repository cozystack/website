---
title: 许可证
linkTitle: 许可证
description: Cozystack 内置开源组件的许可证列表。
weight: 35
source_digest: sha256:920797a9affa6a16c7cb4061ba5bc848eef1f5842e9e43b8c78ba1a74559529b
l10n: mt
translation_review: auto-reviewed
---

本页按组件在平台中的角色分组，列出了 Cozystack 内置的开源组件。
由 Cozystack 维护的 Chart、CRD、控制器和应用 API 均采用 **Apache-2.0** 许可证，下文不再逐一列出。
对于每个上游组件，对应卡片均链接至上游许可证文件。

{{% alert color="info" %}}
本参考基于当前 `next` 组件集合人工整理。
容器镜像可能包含带有各自许可证的其他操作系统软件包和库依赖。
托管运行时（PostgreSQL、MariaDB、Kafka 等）锁定的上游版本可能在 Cozystack 次版本间有所变化——请以你实际运行的 Cozystack 版本为准。
{{% /alert %}}

## 操作系统与 Kubernetes 运行时

{{< oss-cards >}}
{{< oss-card name="Talos Linux" logo="talos" license="MPL-2.0" source="https://github.com/siderolabs/talos/blob/main/LICENSE" description="专为 Kubernetes 节点打造的不可变 Linux 发行版。" >}}
{{< oss-card name="Kubernetes" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/kubernetes/blob/master/LICENSE" description="用于管理集群和租户集群的容器编排核心。" >}}
{{< oss-card name="Kamaji" logo="kamaji" license="Apache-2.0" source="https://github.com/clastix/kamaji/blob/master/LICENSE" description="用于租户 Kubernetes 集群的托管控制平面。" >}}
{{< oss-card name="Cluster API" logo="clusterapi" license="Apache-2.0" source="https://github.com/kubernetes-sigs/cluster-api/blob/main/LICENSE" description="租户 Kubernetes 集群的声明式置备（核心、Operator 以及 Kamaji/KubeVirt 提供程序）。" >}}
{{< oss-card name="KubeVirt" logo="kubevirt" license="Apache-2.0" source="https://github.com/kubevirt/kubevirt/blob/main/LICENSE" description="将虚拟机作为 Kubernetes 原生工作负载运行（核心、CDI、CSI 与实例类型）。" >}}
{{< /oss-cards >}}

## 网络

{{< oss-cards >}}
{{< oss-card name="Cilium" logo="cilium" license="Apache-2.0" source="https://github.com/cilium/cilium/blob/main/LICENSE" description="基于 eBPF 的 CNI，提供 Pod 网络与 NetworkPolicy。" >}}
{{< oss-card name="Kube-OVN" logo="kubeovn" license="Apache-2.0" source="https://github.com/cozystack/kubeovn-chart/blob/main/LICENSE" description="基于 OVN 的虚拟网络，用于 VPC 和浮动 IP。" >}}
{{< oss-card name="Multus CNI" logo="multus" license="Apache-2.0" source="https://github.com/k8snetworkplumbingwg/multus-cni/blob/master/LICENSE" description="为单个 Pod 提供多网卡支持。" >}}
{{< oss-card name="MetalLB" logo="metallb" license="Apache-2.0" source="https://github.com/metallb/metallb/blob/main/LICENSE" description="适用于 Kubernetes Service 的裸金属负载均衡器。" >}}
{{< oss-card name="ingress-nginx" logo="nginx" license="Apache-2.0" source="https://github.com/kubernetes/ingress-nginx/blob/main/LICENSE" description="HTTP Ingress 控制器。" >}}
{{< oss-card name="Gateway API CRDs" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/gateway-api/blob/main/LICENSE" description="标准 Kubernetes Gateway API 定义。" >}}
{{< oss-card name="CoreDNS" logo="coredns" license="Apache-2.0" source="https://github.com/coredns/coredns/blob/main/LICENSE" description="集群 DNS 服务器。" >}}
{{< oss-card name="ExternalDNS" logo="externaldns" license="Apache-2.0" source="https://github.com/kubernetes-sigs/external-dns/blob/master/LICENSE.md" description="将 Kubernetes 资源同步到外部 DNS 提供商。" >}}
{{< oss-card name="Kilo" logo="kilo" license="Apache-2.0" source="https://github.com/squat/kilo/blob/main/LICENSE" description="跨地域分布节点的网状网络。" >}}
{{< oss-card name="Hetzner RobotLB" logo="hetzner" license="MIT" source="https://github.com/Intreecom/robotlb/blob/master/LICENSE" description="适用于 Hetzner 独立服务器的负载均衡器集成。" >}}
{{< oss-card name="kuberture" license="BSD-3-Clause" source="https://github.com/lexfrei/kuberture/blob/master/LICENSE" description="将 EndpointSlice 端点发布为带注解的 Headless Service 供 ExternalDNS 使用。可选组件，默认关闭。" >}}
{{< oss-card name="ouroboros" license="BSD-3-Clause" source="https://github.com/lexfrei/ouroboros/blob/master/LICENSE" description="修复位于 PROXY 协议后端的 Ingress 控制器的 Hairpin-NAT 问题。可选组件，默认关闭。" >}}
{{< /oss-cards >}}

## 存储

{{< oss-cards >}}
{{< oss-card name="LINSTOR / Piraeus" logo="linstor" license="GPL-3.0; Apache-2.0" source="https://github.com/piraeusdatastore/piraeus-operator/blob/v2/LICENSE" description="基于 DRBD 的多副本块存储（LINSTOR 服务端、CSI、调度器扩展、GUI、Piraeus Operator）。" >}}
{{< oss-card name="SeaweedFS" logo="seaweedfs" license="Apache-2.0" source="https://github.com/seaweedfs/seaweedfs/blob/master/LICENSE" description="分布式对象存储，为托管存储桶服务提供底层支持。" >}}
{{< oss-card name="CSI Driver NFS" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-csi/csi-driver-nfs/blob/master/LICENSE" description="NFS CSI 驱动。" >}}
{{< oss-card name="CSI Snapshot Controller" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-csi/external-snapshotter/blob/master/LICENSE" description="外部快照控制器与 VolumeSnapshot CRD。" >}}
{{< oss-card name="Velero" logo="velero" license="Apache-2.0" source="https://github.com/velero-io/velero/blob/main/LICENSE" description="集群与持久卷备份。" >}}
{{< oss-card name="Container Object Storage Interface" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/container-object-storage-interface/blob/main/LICENSE" description="用于托管对象存储的 COSI 控制器。" >}}
{{< oss-card name="S3 Manager" license="Apache-2.0" source="https://github.com/cloudlena/s3manager/blob/main/LICENSE" description="适用于 S3 兼容存储桶的 Web 界面。" >}}
{{< /oss-cards >}}

## 可观测性

{{< oss-cards >}}
{{< oss-card name="VictoriaMetrics Operator" logo="victoriametrics" license="Apache-2.0" source="https://github.com/VictoriaMetrics/operator/blob/master/LICENSE" description="指标存储、采集以及兼容 Prometheus 的查询层。" >}}
{{< oss-card name="Grafana Operator" logo="grafana" license="Apache-2.0" source="https://github.com/grafana/grafana-operator/blob/master/LICENSE" description="管理 Grafana 实例、仪表盘与数据源。" >}}
{{< oss-card name="Fluent Bit" logo="fluent-bit" license="Apache-2.0" source="https://github.com/fluent/fluent-bit/blob/master/LICENSE" description="运行在每个节点上的日志转发器。" >}}
{{< oss-card name="kube-state-metrics" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/kube-state-metrics/blob/main/LICENSE" description="将 Kubernetes 对象状态暴露为监控指标。" >}}
{{< oss-card name="node-exporter" logo="prometheus" license="Apache-2.0" source="https://github.com/prometheus/node_exporter/blob/master/LICENSE" description="采集每个节点的系统与硬件指标。" >}}
{{< oss-card name="Prometheus Operator CRDs" logo="prometheus" license="Apache-2.0" source="https://github.com/prometheus-community/helm-charts/blob/main/LICENSE" description="Prometheus 风格监控资源的 CRD，供 VictoriaMetrics 使用。" >}}
{{< oss-card name="Metrics Server" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes-sigs/metrics-server/blob/master/LICENSE" description="为 HPA 和 `kubectl top` 提供 Kubelet 指标。" >}}
{{< oss-card name="Goldpinger" logo="goldpinger" license="Apache-2.0" source="https://github.com/bloomberg/goldpinger/blob/master/LICENSE" description="跨集群的 Pod 间连通性检查。" >}}
{{< /oss-cards >}}

## 自动扩缩容与资源管理

{{< oss-cards >}}
{{< oss-card name="Vertical Pod Autoscaler" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/autoscaler/blob/master/LICENSE" description="Pod 纵向资源规格自动调整（Chart 许可证：MIT）。" >}}
{{< oss-card name="Cluster Autoscaler" logo="kubernetes" license="Apache-2.0" source="https://github.com/kubernetes/autoscaler/blob/master/LICENSE" description="节点池水平扩缩容。" >}}
{{< oss-card name="Stakater Reloader" logo="reloader" license="Apache-2.0" source="https://github.com/stakater/Reloader/blob/master/LICENSE" description="当 ConfigMap 或 Secret 变更时自动重启关联 Pod。" >}}
{{< /oss-cards >}}

## GPU 与加速器

{{< oss-cards >}}
{{< oss-card name="NVIDIA GPU Operator" logo="nvidia" license="Apache-2.0" source="https://github.com/NVIDIA/gpu-operator/blob/main/LICENSE" description="管理 NVIDIA GPU 的驱动、容器运行时及设备插件生命周期。" >}}
{{< oss-card name="HAMi" logo="hami" license="Apache-2.0" source="https://github.com/Project-HAMi/HAMi/blob/master/LICENSE" description="GPU 共享与切分调度。" >}}
{{< /oss-cards >}}

## GitOps 与平台自动化

{{< oss-cards >}}
{{< oss-card name="Flux" logo="fluxcd" license="Apache-2.0; AGPL-3.0" source="https://github.com/fluxcd/flux2/blob/main/LICENSE" description="GitOps 引擎。ControlPlane Flux Operator 和实例 Chart 采用 AGPL-3.0；上游 Flux 控制器采用 Apache-2.0。" >}}
{{< oss-card name="Aenix etcd Operator" logo="etcd" license="Apache-2.0" source="https://github.com/aenix-io/etcd-operator/blob/main/LICENSE" description="管理供租户 Kamaji 控制平面使用的 etcd 集群。" >}}
{{< oss-card name="cert-manager" logo="cert-manager" license="Apache-2.0" source="https://github.com/cert-manager/cert-manager/blob/master/LICENSE" description="自动化 TLS 证书签发与轮转。" >}}
{{< oss-card name="External Secrets Operator" logo="external-secrets" license="Apache-2.0" source="https://github.com/external-secrets/external-secrets/blob/main/LICENSE" description="将外部 KMS 中的密钥同步到 Kubernetes。" >}}
{{< oss-card name="SAP ClusterSecret Operator" logo="sap" license="Apache-2.0" source="https://github.com/SAP/clustersecret-operator/blob/main/LICENSE" description="跨命名空间复制 Secret。" >}}
{{< oss-card name="Tinkerbell Smee" logo="tinkerbell" license="Apache-2.0" source="https://github.com/tinkerbell/smee/blob/main/LICENSE" description="用于裸金属置备的 iPXE / DHCP 启动服务器。" >}}
{{< oss-card name="Telepresence" logo="telepresence" license="Apache-2.0" source="https://github.com/telepresenceio/telepresence/blob/release/v2/LICENSE" description="连接远程集群进行本地开发（Traffic Manager）。" >}}
{{< /oss-cards >}}

## 身份认证、镜像仓库与管理界面

{{< oss-cards >}}
{{< oss-card name="Keycloak" logo="keycloak" license="Apache-2.0" source="https://github.com/keycloak/keycloak/blob/main/LICENSE.txt" description="用于平台与租户单点登录的 OIDC 提供程序，基于 KubeRocketCI Keycloak Operator 部署。" >}}
{{< oss-card name="Harbor" logo="harbor" license="Apache-2.0" source="https://github.com/goharbor/harbor/blob/main/LICENSE" description="用于容器镜像和 Helm Chart 的 OCI 镜像仓库。" >}}
{{< /oss-cards >}}

## 托管数据库运行时

{{< oss-cards >}}
{{< oss-card name="PostgreSQL" logo="postgresql" license="PostgreSQL License" source="https://www.postgresql.org/about/licence/" description="通过 CloudNativePG Operator（Apache-2.0）管理。" >}}
{{< oss-card name="MariaDB Server" logo="mariadb" license="GPL-2.0" source="https://github.com/MariaDB/server/blob/main/COPYING" description="通过 mariadb-operator（MIT）管理。" >}}
{{< oss-card name="MongoDB (Percona Server)" logo="mongodb" license="SSPL-1.0" source="https://github.com/percona/percona-server-mongodb/blob/master/LICENSE-Community.txt" description="通过 Percona Operator for MongoDB（Apache-2.0）管理。" >}}
{{< oss-card name="ClickHouse" logo="clickhouse" license="Apache-2.0" source="https://github.com/ClickHouse/ClickHouse/blob/master/LICENSE" description="Server 与 Keeper，通过 Altinity ClickHouse Operator（Apache-2.0）管理。" >}}
{{< oss-card name="OpenSearch" logo="opensearch" license="Apache-2.0" source="https://github.com/opensearch-project/OpenSearch/blob/main/LICENSE.txt" description="通过 opensearch-k8s-operator（Apache-2.0）管理。" >}}
{{< oss-card name="Qdrant" logo="qdrant" license="Apache-2.0" source="https://github.com/qdrant/qdrant/blob/master/LICENSE" description="向量数据库，通过上游 Qdrant Helm Chart 部署。" >}}
{{< oss-card name="FoundationDB" logo="foundationdb" license="Apache-2.0" source="https://github.com/apple/foundationdb/blob/main/LICENSE" description="通过 FoundationDB Kubernetes Operator（Apache-2.0）管理。" >}}
{{< oss-card name="Redis" logo="redis" license="RSALv2 or SSPLv1 (7.x) / AGPLv3 (8.x)" source="https://redis.io/legal/licenses/" description="通过 Spotahome Redis Operator（Apache-2.0）管理。Cozystack 支持 Redis 7.4 和 Redis 8。" >}}
{{< /oss-cards >}}

## 托管消息与缓存运行时

{{< oss-cards >}}
{{< oss-card name="Apache Kafka" logo="kafka" license="Apache-2.0" source="https://github.com/apache/kafka/blob/trunk/LICENSE" description="通过 Strimzi Kafka Operator（Apache-2.0）管理。" >}}
{{< oss-card name="NATS" logo="nats" license="Apache-2.0" source="https://github.com/nats-io/nats-server/blob/main/LICENSE" description="轻量级消息服务器，通过上游 NATS Helm Chart 部署。" >}}
{{< oss-card name="RabbitMQ" logo="rabbitmq" license="MPL-2.0; Apache-2.0 for some files" source="https://github.com/rabbitmq/rabbitmq-server/blob/main/LICENSE" description="通过 RabbitMQ Cluster Operator（MPL-2.0）管理。" >}}
{{< oss-card name="OpenBao" logo="openbao" license="MPL-2.0" source="https://github.com/openbao/openbao/blob/main/LICENSE" description="HashiCorp Vault 的密钥管理分支，通过上游 OpenBao Helm Chart 部署。" >}}
{{< /oss-cards >}}

## 托管网络服务

{{< oss-cards >}}
{{< oss-card name="HAProxy" logo="haproxy" license="GPL-2.0 with exceptions" source="https://github.com/haproxy/haproxy/blob/master/LICENSE" description="用于托管 TCP 负载均衡器服务。" >}}
{{< oss-card name="Outline Server (Shadowsocks)" logo="outline" license="Apache-2.0" source="https://github.com/OutlineFoundation/outline-server/blob/master/LICENSE" description="为托管 VPN 服务提供底层支持。" >}}
{{< /oss-cards >}}
