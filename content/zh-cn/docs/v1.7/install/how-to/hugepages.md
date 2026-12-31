---
title: 如何启用 Hugepages
linkTitle: 启用 Hugepages
description: 如何启用 Hugepages
weight: 130
source_digest: sha256:136252d8512addd5da6d716bee41d2f956b3cd88fa29f53a27c3cd0ecfacc62d
l10n: mt
translation_review: auto-reviewed
---

可以在初始安装时或安装后的任意时刻为 Cozystack 启用 Hugepages。
如果在安装后应用此配置，需要重启整个节点。

更多详情请参阅 Linux 内核文档：[HugeTLB Pages](https://docs.kernel.org/admin-guide/mm/hugetlbpage.html)。


## 使用 Talm

需要 Talm `v0.16.0` 或更高版本。

1.  在 `values.yaml` 中添加以下行：

    ```yaml
    ...
    certSANs: []
    nr_hugepages: 3000
    ```
    
    `vm.nr_hugepages` 表示以 2 MiB 为单位的大页数量。

1.  应用配置：

    ```bash
    talm apply -f nodes/node0.yaml
    ```

1.  最后，重启节点：

    ```bash
    talm -f nodes/node0.yaml reboot
    ```

## 使用 talosctl

1.  在节点模板中添加以下行：

    ```yaml
    machine:
      sysctls:
        vm.nr_hugepages: "3000"
    ```
    
    `vm.nr_hugepages` 表示以 2 MiB 为单位的大页数量。

1.  应用配置：

    ```bash
    talosctl apply -f nodetemplate.yaml -n 192.168.123.11 -e 192.168.123.11
    ```

1.  重启节点：

    ```bash
    talosctl reboot -n 192.168.123.11 -e 192.168.123.11
    ```
