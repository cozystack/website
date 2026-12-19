---
title: Kubernetes 安装故障排查
linkTitle: 故障排查
description: 解决使用 `talm`、`talos-bootstrap` 或 `talosctl` 安装 Kubernetes 时可能遇到的常见问题。
weight: 40
aliases: null
source_digest: sha256:61ae664ab7bfa8aafc833e1bd5e7d68a2ee7fdda7201873fb8221e31b049d0e7
l10n: mt
translation_review: auto-reviewed
---

本页面介绍如何解决使用 `talm`、`talos-bootstrap` 或 `talosctl` 安装 Kubernetes 时可能遇到的典型问题。

## 报错：`No Talos nodes in maintenance mode found!`

如果遇到 `talos-bootstrap` 脚本未检测到任何节点的问题，请按以下步骤排查并解决：

1.  验证网段

    确保你在与节点相同的网段内运行脚本。这是脚本与节点通信的关键前提。

1.  使用 Nmap 发现节点

    运行以下命令检查 `nmap` 是否能够发现你的节点：

    ```bash
    nmap -Pn -n -p 50000 192.168.0.0/24
    ```
    
    该命令会扫描网络中监听端口 `50000` 的节点。
    输出结果应列出该网段内所有监听此端口的节点，表明这些节点网络可达。

1.  验证 talosctl 连通性

    接下来，验证 `talosctl` 能否连接到特定节点（尤其是在节点处于维护模式时）：
    
    ```bash
    talosctl -e "${node}" -n "${node}" get machinestatus -i
    ```
    
    如果收到类似以下错误，通常意味着本地的 `talosctl` 二进制版本过旧：
    
    ```console
    rpc error: code = Unimplemented desc = unknown service resource.ResourceService
    ```
    
    将 `talosctl` 更新至最新版本通常即可解决此问题。

1.  以调试模式运行 talos-bootstrap

    如果上述步骤仍无法解决问题，可以以调试模式运行 `talos-bootstrap` 以获取更多信息。
    
    使用 `-x` 选项执行脚本以开启调试模式：
    
    ```bash
    bash -x talos-bootstrap
    ```
    
    注意出错前显示的最后一条命令，它通常指明了执行失败的命令，可为进一步排查提供线索。

# 修复 Talos 节点上的 ext-lldpd
在 Talos 中等待某个运行时服务会导致 Talos 控制台一直停留在 booting 状态；如果需要使用 lldpd，可以对节点应用 patch，
请在确认 `talosctl` 连通性正常后继续操作：
```bash
cat > lldpd.patch.yaml <<EOF
apiVersion: v1alpha1
kind: ExtensionServiceConfig
name: lldpd
configFiles:
  - content: |
      configure lldp status disabled
    mountPath: /usr/local/etc/lldp/lldpd.conf
EOF
```
要将此 patch 应用到特定节点，请运行：
```bash
talosctl patch mc -p @lldpd.patch.yaml -n <node> -e <node>
```

检查哪些节点安装了 lldpd：
```bash
node_net='192.168.100.0/24'
nmap -Pn -n -T4 -p50000 --open -oG - $node_net  | awk '/50000\/open/ { system("talosctl get extensions -n "$2" -e "$2" | grep lldpd") }'
```

如果要对所有节点应用 patch：
```bash
nmap -Pn -n -T4 -p50000 --open -oG - $node_net  | awk '/50000\/open/ {print "talosctl patch mc -p @lldpd.patch.yaml -n "$2" -e "$2" "}'
```

在 Talos 控制台上验证状态：
```bash
talosctl dashboard -n $(nmap -Pn -n -T4 -p50000 --open -oG - $node_net | awk '/50000\/open/ {print $2}' | paste -sd,)
```
