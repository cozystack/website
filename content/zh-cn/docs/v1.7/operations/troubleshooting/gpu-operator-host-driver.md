---
title: 在预装了 NVIDIA 驱动的宿主机上 GPU 直通失败
linkTitle: GPU Operator：宿主机驱动
description: 说明为何节点已通过 apt 安装 NVIDIA 驱动时 vfio-manager 会拒绝绑定 vfio-pci，以及如何恢复节点。
weight: 30
source_digest: sha256:50368730258452e631d021c1aab322c2a93b2b69166f1396de3f4a2617f8cc66
l10n: mt
translation_review: auto-reviewed
---

`cozystack.gpu-operator` 组件包的 `default`（直通）变体假定 GPU **仅由宿主机内核的 `vfio-pci` 驱动接管，没有其他驱动占用**。如果节点已经通过发行版包管理器安装了 NVIDIA 驱动，operator 检测到后会拒绝介入，从而导致直通配置始终无法完成。

已于 2026-05-28 基于 `gpu-operator` chart v26.3.1 与 `nvcr.io/nvidia/cloud-native/k8s-driver-manager:v0.10.0`，在预装 `nvidia-driver-580-open` 580.82.07 的 Ubuntu 24.04 宿主机上完成验证。

{{< note >}}

如果你希望在**容器**而非虚拟机中使用 GPU，则完全不需要执行此恢复流程——请直接使用 [`container` 变体](/docs/v1.7/operations/gpu-container-workloads/)，它专为这种宿主机形态设计，且会保留宿主机驱动。

{{< /note >}}

## 故障现象

执行 `kubectl get pods -n cozy-gpu-operator` 会看到 `nvidia-vfio-manager-*` 卡在 `Init:Error` 或 `Init:CrashLoopBackOff` 状态——初始化容器检测到宿主机驱动后以非零状态码退出，因此 kubelet 会不断重启它。

其日志显示跳过了绑定步骤：

```text
Host driver detected: 580.82.07
NVIDIA GPU driver is already pre-installed on the node,
  disabling the containerized driver
Labeling node <NODE> with nvidia.com/gpu.deploy.driver=pre-installed
```

随后 `nvidia-sandbox-validator` 进入崩溃循环：

```text
Error: error validating vfio-pci driver installation:
  device not bound to 'vfio-pci'; device: 0000:18:00.0 driver: 'nvidia'
```

`lspci -nnk -d 10de:` 仍显示每块目标 GPU 的状态为 `Kernel driver in use: nvidia`，节点带有标签 `nvidia.com/gpu.deploy.driver=pre-installed`，且以下命令返回 `{}`（未注册任何 GPU 资源）：

```bash
kubectl get node <NODE> -o json | jq '.status.allocatable | with_entries(select(.key | startswith("nvidia.com/")))'
```

## 原因分析

该 chart 的 `vfio-manager` DaemonSet 会运行上游 NVIDIA `k8s-driver-manager` 初始化容器并调用 `uninstall_driver` 子命令。该执行路径会调用 Go 方法 `(*DriverManager).isHostDriver`，执行 `chroot /host nvidia-smi --query-gpu=driver_version --format=csv,noheader`，并将任何非空标准输出视作“存在宿主机驱动”。它不会预先检查文件是否存在——如果缺少 `nvidia-smi`，chroot 执行报错，`isHostDriver` 返回 `false`，这正是干净宿主机上的预期路径：随后 operator 继续执行卸载流程，`vfio-manager` 按设计绑定 `vfio-pci`。

一旦检测结果为正，该程序就会打印 `Host driver detected: <ver>`，为节点打上 `nvidia.com/gpu.deploy.driver=pre-installed` 标签并退出。

**`FORCE_REINSTALL` 无法绕过此检查。** `k8s-driver-manager` v0.10.0 虽然暴露了 `FORCE_REINSTALL` / `--force-reinstall` 环境变量和命令行标志，但它们控制的只是 `uninstallDriver` 内部较靠后的“已加载相同配置”分支，而非顶部的 `isHostDriver` 短路逻辑。运维人员设置该参数并期望绕过检查时，可能会误判为软件缺陷。目前并没有针对 `isHostDriver` 保护检查本身的关闭开关。

## 恢复步骤：清理宿主机

彻底清除宿主机上的 NVIDIA 驱动软件栈并将相关内核模块加入黑名单，避免宿主机再次接管 GPU。

需要注意两个坑：第一，此处使用 `apt autoremove` 非常危险，因为 `nvidia-` 前缀同时被 NVIDIA DOCA / Mellanox / InfiniBand 用户态组件使用，在 GPU 与 RDMA 融合部署的宿主机上盲目自动清理可能会破坏 RDMA。第二，硬编码 `apt purge 'nvidia-*' 'cuda-*'` 同样不可靠——`apt` 会将 `*` 视为覆盖整个缓存的正则表达式，只要其中任意一个模式在缓存中无匹配项（例如未配置 NVIDIA CUDA 仓库的宿主机上的 `cuda-*`），**就会中止整个事务，什么也不清除**。正确做法是从实际已安装的软件包构建清理列表：

```bash
# dpkg-query patterns are true globs over INSTALLED packages: no
# zero-match abort (unlike apt's cache-wide regex) and no accidental
# substring over-match. List first, then review before purging.
dpkg-query -W -f '${Package}\n' 'nvidia-*' 'libnvidia-*' 'cuda-*' 2>/dev/null
```

清除前请仔细核对列表：

- `nvidia-dkms-*` 和 `nvidia-kernel-*` 是核心内核组件——若不将其移除，DKMS 会在下次重启时重新编译 `nvidia.ko`，而显式调用 `modprobe` 可绕过下方配置的黑名单。
- 在 **GPU 与 RDMA 融合部署的宿主机**上，请从待清除列表中排除属于 NVIDIA DOCA / Mellanox OFED 的任何 `libnvidia-*` 软件包，否则会破坏 RDMA。
- 如果输出列表为**空**，说明驱动是通过 NVIDIA 的 `.run` 安装程序而非 apt 安装的——请执行 `sudo nvidia-uninstall` 替代下方的 `apt purge`。

接着清除核对后的软件包列表、将模块加入黑名单，并重新生成 initramfs：

```bash
# Replace with the packages you kept from the list above.
sudo apt purge nvidia-driver-580-open nvidia-dkms-580-open <...>

sudo tee /etc/modprobe.d/blacklist-nvidia.conf > /dev/null <<'EOF'
blacklist nouveau
blacklist nvidia
blacklist nvidia_drm
blacklist nvidia_modeset
blacklist nvidia_uvm
blacklist nvidia_peermem
EOF

# -k all rebuilds EVERY installed kernel's initramfs (plain -u touches
# only the running kernel), so a just-upgraded kernel also boots with
# the blacklist and cannot re-claim the GPU.
sudo update-initramfs -u -k all
sudo reboot
```

## 确认宿主机已清理干净

由于初始化容器检测到宿主机驱动后以非零状态码退出，两个 DaemonSet 的 Pod 处于 `Init:CrashLoopBackOff` 状态并**会自动重试**——手动删除它们只是为了跳过最长 5 分钟的退避等待窗口。

```bash
# Should print nothing.
lsmod | grep -E '^(nvidia|nouveau)'

# command -v matches what isHostDriver does (PATH lookup inside the
# chroot), so it also catches /usr/local/bin/nvidia-smi left by a .run
# or CUDA-toolkit install. Prints "ok: gone" on success.
command -v nvidia-smi >/dev/null && echo "STILL PRESENT — purge incomplete" || echo "ok: gone"

# A leftover DKMS module rebuilds nvidia.ko on the next kernel update
# and an explicit modprobe bypasses the blacklist — should print nothing.
dkms status | grep -i nvidia

# Skip the CrashLoopBackOff backoff window by deleting the stuck pods.
# The DaemonSet labels are operator-managed and not stable across
# gpu-operator versions, so delete by name pattern — anchored so the
# match is the two DaemonSets and nothing else.
kubectl -n cozy-gpu-operator get pods -o name \
  | grep -E '^pod/(nvidia-vfio-manager|nvidia-sandbox-validator)-' \
  | xargs -r kubectl -n cozy-gpu-operator delete
```

几分钟内，`vfio-manager` 应会将每块目标 GPU 绑定至 `vfio-pci`，且节点的 `allocatable` 中会出现已注册的 GPU 资源：

```bash
lspci -nnk -d 10de: | grep 'Kernel driver in use'
# Kernel driver in use: vfio-pci

kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{": "}{.status.allocatable}{"\n"}{end}' | grep nvidia.com
```

## 清除残留标签

有一个标签**不会**被自动清理。初始化容器曾设置了 `nvidia.com/gpu.deploy.driver=pre-installed`，但 operator 的成功路径只会恢复操作数标签——`k8s-driver-manager` v0.10.0 中的 `rescheduleGPUOperatorComponents` 只会处理 validator、toolkit 和 device-plugin 标签，不会触碰 `deploy.driver`。因此节点会一直保留 `pre-installed` 标签：这不仅与“故障现象”一节中的排查依据相同而容易造成误导，而且如果该节点日后切换为容器工作负载，还会导致容器化驱动 DaemonSet 被禁用。

```bash
# Nothing on the success path resets this label; clear it so it does not
# mislead future debugging or block a later container-workload switch.
kubectl label node <NODE> nvidia.com/gpu.deploy.driver-
```

## 已知限制

检测到预装驱动即跳过的行为源于上游 [`NVIDIA/k8s-driver-manager`](https://github.com/NVIDIA/k8s-driver-manager) Go 二进制文件的 `cmd/driver-manager/main.go`：`(*DriverManager).uninstallDriver` 会调用 `(*DriverManager).isHostDriver`，且在 `:v0.10.0` 中没有任何内置关闭选项。

因此，需要为非 Kubernetes 工作负载保留 NVIDIA 宿主机驱动的主机，无法将同一块 GPU 共享给直通变体使用。可行的替代路径有两条：

- 如果工作负载可以以容器而非虚拟机的形式运行，请**使用 [`container` 变体](/docs/v1.7/operations/gpu-container-workloads/)**。它面向通过 apt 安装驱动的宿主机形态，无需解绑宿主机驱动即可将 GPU 暴露给 Pod，因此不需要卸载清理。
- **上游覆盖开关**：只有在上游为 `isHostDriver` 提供环境变量覆盖开关，才能从根本上允许直通变体与宿主机驱动共存。该需求已在 [NVIDIA/k8s-driver-manager#191](https://github.com/NVIDIA/k8s-driver-manager/issues/191) 中提出，目前仍处于未关闭状态。

Talos 不受此问题影响：Talos 镜像仅内置 `vfio-pci` 扩展而不含宿主机 NVIDIA 软件栈，因此干净宿主机检查会直接通过。本页适用于你自行安装了宿主机驱动的发行版——典型情况是通过 `apt install nvidia-driver-*` 或等效方式安装的 Ubuntu、Debian 或 RHEL。
