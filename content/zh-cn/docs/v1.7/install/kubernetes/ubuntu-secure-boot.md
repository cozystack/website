---
title: Ubuntu Secure Boot：DRBD 前置条件
linkTitle: Ubuntu + Secure Boot
description: 通过从 LINBIT PPA 预装 drbd-dkms，为启用了 UEFI Secure Boot 的 Ubuntu LTS 主机准备非 Talos 环境下的 Cozystack 安装条件
weight: 52
source_digest: sha256:c7dffd1ba83ba9b46e96208815ba2997fd11c616d6bbcd46e1be355830380880
l10n: mt
translation_review: auto-reviewed
---

本页仅涵盖在启用了 UEFI Secure Boot 的 Ubuntu 主机上安装 Cozystack 所需的一项前置条件。如果你的节点运行 Talos Linux，或是禁用了 Secure Boot 的 Ubuntu，可以跳过本页——默认的 piraeus-operator 流程能够直接处理这些场景。

## 为什么需要此步骤

Cozystack 使用 [LINSTOR](https://linbit.com/linstor/) 提供多副本块存储，而 LINSTOR 依赖 DRBD 9.x 内核模块。Cozystack 附带的 piraeus-operator 默认会在**每个节点上于运行时从源码编译 DRBD**，并通过 `insmod` 加载该模块。

在启用了 UEFI Secure Boot 的主机上，内核的 lockdown 子系统会在加载时拒绝未签名的模块：

```text
insmod: ERROR: could not insert module ./drbd.ko: Key was rejected by service
```

（当加载器镜像设置了 `LB_SELINUX_AS` 时，前面可能还会出现一行 `chcon: can't apply partial context to unlabeled file './drbd.ko'`——这是一条无害警告，与模块加载失败无关。）

由于编译出的 `.ko` 文件未使用主机信任的任何密钥进行签名，`init_module()` 会调用失败，导致 linstor satellite Pod 始终无法进入 `Ready` 状态，Cozystack 存储也无法正常工作。

这种情况常见于裸金属 Ubuntu 安装以及默认启用 Secure Boot 的云主机规格。AWS、GCP 和 Azure 上的标准云虚拟机镜像通常未强制启用 Secure Boot，默认的 piraeus-operator 流程可以直接正常工作。

本指南仅适用于 Ubuntu LTS。Debian 12 在 Secure Boot 下也存在同样的 DRBD 未签名模块问题，但 LINBIT 并未发布 Debian PPA——使用 Debian 12 的运维人员必须使用 LINBIT 客户门户的 apt 镜像源，或手动构建并签名 drbd-dkms。RHEL/SUSE 流程（由 LINBIT 维护的含预签名 kmod 的 RPM 仓库）超出本指南范围。

## 推荐修复方案：在主机上预装 drbd-dkms

在部署 Cozystack **之前**，在每个节点上安装 LINBIT 发布的 `drbd-dkms` 软件包，随后添加 `usermode_helper=disabled` 的 modprobe.d 配置文件，并屏蔽（mask）主机侧的 `drbd.service`。最小化 Ubuntu 云镜像默认不包含 `add-apt-repository`，如缺失请先安装 `software-properties-common`。在每个节点上的完整流程如下：

1. 添加 LINBIT PPA 并安装 `drbd-dkms`。该软件包会通过 Ubuntu 标准的 `shim-signed` + dkms 流水线处理：
   - 首次执行 dkms 安装且不存在现有 MOK 时，Ubuntu 的 `shim-signed` postinst 脚本会在 `/var/lib/shim-signed/mok/MOK.priv` 和 `/var/lib/shim-signed/mok/MOK.der` 生成每台主机专属的签名密钥对（在 `/etc/dkms/framework.conf` 中以 `mok_signing_key` / `mok_certificate` 引用）。
   - dkms 会针对当前运行的内核编译模块，并使用该密钥为新构建的 `.ko` 文件签名。
   - 在 `apt-get install` 期间，debconf 会提示运维人员输入注册密码，并通过 `mokutil --import` 将对应公钥加入 MOK 注册队列。**如果以非交互方式执行安装**（`DEBIAN_FRONTEND=noninteractive`），系统会跳过该提示，运维人员必须在安装完成后手动运行 `mokutil --import /var/lib/shim-signed/mok/MOK.der`。
2. 写入 `/etc/modprobe.d/cozystack-drbd.conf`，内容为 `options drbd usermode_helper=disabled`。piraeus-operator 的 DaemonSet 会在加载器上设置 `LB_FAIL_IF_USERMODE_HELPER_NOT_DISABLED=yes`，因此如果主机加载的模块未配置该参数，加载器将会失败（参见 LINBIT/drbd 的 [`entry.sh` 第 332 行](https://github.com/LINBIT/drbd/blob/8c279459a32823b495a2649fc6dafc9fdfac1c7f/docker/entry.sh#L332)以及 piraeus-operator [satellite DaemonSet](https://github.com/piraeusdatastore/piraeus-operator/blob/3bf3e75a142f69534609a6323c88db29150047a2/pkg/resources/satellite/satellite/daemonset.yaml) 中的环境变量配置）。
3. 运行 `systemctl mask drbd.service`。`drbd-utils` 会作为 `drbd-dkms` 的强制 apt 依赖被一并安装到主机，并附带一个 `drbd.service` 单元；如果不慎启用，它会与 piraeus-operator 的 satellite 容器产生竞争。
4. 写入 `/etc/modules-load.d/cozystack-drbd.conf`，内容为 `drbd`，确保 `systemd-modules-load.service` 在每次开机时自动加载该模块。如果没有此文件，主机将依赖 `drbd-utils` 软件包自带的 `modules-load.d` 条目（如果存在），而不同发行版本之间的行为并不一致——显式配置可以消除不确定性，并与配套 Ansible playbook 写入的路径保持一致。
5. **重启每个节点并在 shim 控制台确认 MOK 注册**（Enroll MOK → View key → Continue → 输入第 1 步在 debconf 提示或 `mokutil --import` 中设置的密码）。每个节点都需要重启一次，以便运维人员在 shim 的 MOK Manager 中完成确认。此步骤无法自动化——这是 UEFI Secure Boot 的安全机制设计。
6. 完成注册后，内核即可信任该签名密钥，由 dkms 构建的 DRBD 模块也会携带正确参数正常加载。

一旦主机以 `usermode_helper=disabled` 加载了 DRBD 9.x，piraeus-operator 的加载器会在 Pod 启动时检测到主机已加载该模块并直接正常退出，不再尝试自行编译和 `insmod`。无需在 operator 侧进行任何额外配置。

## 自动化方案：ansible-cozystack

[`cozystack/ansible-cozystack`](https://github.com/cozystack/ansible-cozystack) collection 正在通过 [PR #39](https://github.com/cozystack/ansible-cozystack/pull/39) 扩展以自动化完成上述安装流程。该 PR 合并后，`examples/ubuntu/prepare-ubuntu.yml` 将自动添加 LINBIT PPA、安装 `drbd-dkms`、写入包含 `options drbd usermode_helper=disabled` 的 `/etc/modprobe.d/cozystack-drbd.conf`、屏蔽主机侧 `drbd.service` 并尝试立即加载模块。PR 合并后需要了解的变量如下：

- `cozystack_enable_drbd_dkms`（默认 `true`）——在 Talos 主机或禁用 Secure Boot 且希望使用集群内编译路径的环境中设为 `false`。
- `cozystack_drbd_ppa`（默认 `ppa:linbit/linbit-drbd9-stack`）——可指向 LINBIT 软件源的 Launchpad 镜像。
- `cozystack_drbd_supported_releases`（默认 `[jammy, noble]`）——待 LINBIT 支持新的 Ubuntu 版本系列后，可在 inventory 中扩展此列表。

在该 PR 合并之前，请按照下文的手动方案操作。两种流程在主机上产生的最终状态完全一致。

playbook（或手动步骤）执行完成后，请**重启每个节点**并在 shim 控制台确认 MOK 注册。随后在相同节点上重新运行 playbook，第二次运行应报告 `changed=0` 且 modprobe 执行成功。

{{% alert color="warning" %}}
**MOK 注册是交互式的，且需逐节点完成**。运维人员必须在下次重启时接入每个节点的控制台（物理控制台、IPMI 或 KVM），并在 shim 的 MOK Manager 中完成确认。此过程没有 Kubernetes 层面的替代方案——Secure Boot 下的内核模块签名属于主机固件层面的约束。
{{% /alert %}}

## 手动方案

对于不使用 Ansible 的运维人员，可在每台 Ubuntu LTS 节点上执行以下等效步骤：

```bash
# 1. Install add-apt-repository (not present on minimal cloud images).
sudo apt-get update
sudo apt-get install --yes software-properties-common

# 2. Add LINBIT PPA and install drbd-dkms. During the install, debconf
#    prompts for a one-time MOK enrollment password — choose any
#    password you can re-enter at the shim console after reboot.
sudo add-apt-repository --yes ppa:linbit/linbit-drbd9-stack
sudo apt-get install --yes drbd-dkms

# 3. Configure the required module parameter.
sudo tee /etc/modprobe.d/cozystack-drbd.conf <<'EOF'
options drbd usermode_helper=disabled
EOF

# 4. Mask the host drbd.service so it cannot race piraeus-operator.
sudo systemctl mask drbd.service

# 5. Persist the module load on boot. The drbd-utils package's own
#    /lib/modules-load.d/ entry has varied across releases; an explicit
#    /etc/ entry overrides anything in /lib/ and removes the ambiguity.
echo drbd | sudo tee /etc/modules-load.d/cozystack-drbd.conf

# 6. Reboot. At the shim MOK Manager menu, choose:
#    Enroll MOK -> View key -> Continue -> Yes -> enter the password
#    you set at the debconf prompt during step 2.
sudo reboot
```

重启完成后，验证模块已使用正确参数加载：

```bash
cat /sys/module/drbd/parameters/usermode_helper
# expected: disabled
```

之后按常规流程部署 Cozystack 即可。piraeus-operator 加载器会检测到主机已加载 DRBD 并正常退出。

## 部署时的执行机制

当 piraeus-operator 的 satellite Pod 在节点上启动时，其 `drbd-module-loader` initContainer 会执行 [LINBIT/drbd 的 `entry.sh`](https://github.com/LINBIT/drbd/blob/master/docker/entry.sh)。当主机已经加载 DRBD 时，第 328–339 行会跳过编译与 insmod 路径：

```sh
if grep -q '^drbd ' /proc/modules; then
    echo "DRBD module is already loaded"
    [[ $LB_FAIL_IF_USERMODE_HELPER_NOT_DISABLED == yes ]] \
        && ! grep -qw disabled /sys/module/drbd/parameters/usermode_helper \
        && die "..."
    drbd_matches_min_version "$LB_DRBD_MIN_LOADED_VERSION" || die "..."
    exit 0
fi
```

脚本会检查两个前提条件：

1. 模块必须以 `usermode_helper=disabled` 加载。上述 modprobe.d 配置文件已满足此条件。
2. 已加载的版本必须满足 `LB_DRBD_MIN_LOADED_VERSION`。piraeus-operator 的 DaemonSet 将该值设为 `9`，而 LINBIT 的 `drbd-dkms` 提供 DRBD 9.x，因此自动满足。

两个条件均满足 → `exit 0` → satellite Pod 继续启动。无需对 piraeus-operator 或 LinstorSatelliteConfiguration 做任何 operator 侧更改。

## 替代方案

- **Talos Linux**（[指南](/docs/v1.7/guides/talos/)）在其系统扩展中自带预签名的 DRBD 模块，完全不存在此类问题。如果不需要自定义 Linux 发行版，推荐在新建部署中使用 Talos Linux。
- 在主机的 UEFI 固件中**禁用 Secure Boot**。禁用后，默认的集群内编译路径无需修改即可正常运行。对于将 Secure Boot 纳入安全基线的服务器集群，这种做法在运维上并不可取，但仍不失为一种有效的权宜之计。
- 使用自有企业 CA **手动构建并签名 drbd-dkms**。这通常是已搭建自有 MOK / shim 签名基础设施的生产环境采用的做法，超出本指南范围。

## 故障排查

**安装 dkms 后运行 `modprobe drbd` 返回 `Key was rejected by service`** ——dkms 生成的 MOK 密钥已加入队列但尚未完成注册。请重启节点并在 shim 控制台确认注册（Enroll MOK → View key → Continue → 输入 dkms 密码），然后重新运行 modprobe。

**`cat /sys/module/drbd/parameters/usermode_helper` 的输出不是 `disabled`** ——缺少 modprobe.d 配置文件，或模块在写入该文件之前就已加载。确认配置文件就位后运行 `sudo rmmod drbd && sudo modprobe drbd`，或者重启节点。

**即使在主机安装后，piraeus-operator 加载器 Pod 仍输出日志 `Could not load DRBD kernel modules`** ——通过 `kubectl --namespace cozy-linstor describe pod --selector app.kubernetes.io/component=linstor-satellite` 检查 `LB_DRBD_MIN_LOADED_VERSION`，并在主机上运行 `cat /proc/drbd`。主机模块版本必须不低于加载器要求的最低版本（piraeus-operator DaemonSet 中为 `9`）。LINBIT PPA 提供的 `drbd-dkms` 为 9.x，因此通常不会触发此问题。

**Ubuntu 26.04+ 或过渡版本（Oracular 24.10、Plucky 25.04）** ——LINBIT 的 PPA 仅为其当前维护的 LTS 系列发布 `drbd-dkms`。请查看 [PPA 详情页](https://launchpad.net/~linbit/+archive/ubuntu/linbit-drbd9-stack)获取当前支持的版本列表。在不受支持的版本上，添加 PPA 会因 Release 文件返回 404 而失败。此时可以手动构建并签名 drbd-dkms、降级到受支持的 LTS 版本，或等待 LINBIT 为你的版本发布软件包。使用 Ansible 的运维人员可在 LINBIT 发布支持后扩展 `cozystack_drbd_supported_releases`。
