---
title: LINSTOR 控制器崩溃循环故障排查
linkTitle: LINSTOR：控制器问题
description: 说明如何解决 LINSTOR 控制器相关问题。
weight: 100
source_digest: sha256:dcd9947cc81859ae2d1f90aac6a47789ad7b89db40c87d59c1c65cb26a40d925
l10n: mt
translation_review: auto-reviewed
---

## 重启控制器

如果控制器处于运行状态但看似空闲或无响应，可尝试将其重启。
此操作是幂等且安全的：挂起（未完成）的任务会在重启后自动恢复。


## LINSTOR 控制器崩溃循环

如果 `linstor-controller` 无法启动，但日志中没有有用信息，可以提高其日志级别
（最高级别为 `TRACE`）。

提高日志级别的 `LINSTORCluster` CR 示例：

```yaml
apiVersion: piraeus.io/v1
kind: LINSTORCluster
spec:
  controller:
    podTemplate:
      spec:
        containers:
          - name: linstor-controller
            env:
              # both settings are used by linstor-controller
              - name: LS_LOG_LEVEL
                value: TRACE
              - name: LS_LOG_LEVEL_LINSTOR
                value: TRACE
```

注意：如果 `linstor-controller` 并未处于崩溃循环，而你只是需要提高日志级别，
可以使用以下命令在运行时*临时*调整：

```bash
linstor controller set-log-level --global TRACE
```

此设置会在控制器重启后重置为初始值。


## 证书过期后 LINSTOR 无响应

如果你为 LINSTOR 配置了内部 TLS 通信，证书会自动创建和轮换。
但目前存在一个已知问题 [piraeusdatastore/piraeus-operator#701](https://github.com/piraeusdatastore/piraeus-operator/issues/701)：
组件在证书轮换后不会自动加载新证书。
临时解决办法是手动重启所有 LINSTOR 组件。

请严格按以下顺序执行：

1.  重启 `linstor-controller`。
2.  逐一重启每个 satellite，切勿一次性全部重启。
    每重启一个 satellite 后，先检查其日志确认无报错，再继续下一个。
3.  再次重启 `linstor-controller`。
    这一步是必要的，因为控制器也会主动向 satellite 发起连接，在 satellite 重启后可能不会自动重连。
4.  重启所有其余 LINSTOR 组件。
