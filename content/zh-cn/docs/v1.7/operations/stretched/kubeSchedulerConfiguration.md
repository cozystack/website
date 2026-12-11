---
title: Kube scheduler 配置
linkTitle: Kube scheduler 配置
description: Kube scheduler 配置
weight: 20
aliases:
- /docs/v1.7/stretched/kubeSchedulerConfiguration
source_digest: sha256:dce40131963501a1ea03921c45a6f68b0949907f24c94534ef96cec39424f365
l10n: mt
translation_review: auto-reviewed
---

## 为节点打标签

```bash
kubectl label node <nodename> topology.kubernetes.io/zone=A
```

## 创建全局应用拓扑分布约束

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: cozystack-scheduling
  namespace: cozy-system
data:
  globalAppTopologySpreadConstraints: |
    topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: DoNotSchedule
```

## 配置 PodTopologySpread

参见：https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/#cluster-level-default-constraints

对于 Talm 安装：
添加到 `templates/_helpers.tpl` 中。

```yaml
cluster:
...
  scheduler:
    config:
      apiVersion: kubescheduler.config.k8s.io/v1beta3
      kind: KubeSchedulerConfiguration
      profiles:
        - schedulerName: default-scheduler
          pluginConfig:
            - name: PodTopologySpread
              args:
                defaultConstraints:
                  - maxSkew: 1
                    topologyKey: topology.kubernetes.io/zone
                    whenUnsatisfiable: ScheduleAnyway
                defaultingType: List
```

应用更改：

```bash
talm template -f nodes/node1.yaml -I
talm apply -f nodes/node1.yaml
```
