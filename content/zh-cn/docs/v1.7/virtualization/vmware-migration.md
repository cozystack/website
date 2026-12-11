---
title: 从 VMware vSphere 迁移虚拟机
linkTitle: VMware 迁移
description: 使用虚拟机导入 API 将虚拟机从 VMware vSphere 迁移至 Cozystack 租户
weight: 64
source_digest: sha256:39a84b354aed9219615e86b3fb9531db2c3cc41db2699065c10618e7370cd21b
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何使用 `forklift.cozystack.io` 导入 API 将虚拟机从 VMware vSphere 迁移到 Cozystack 租户中。迁移过程由集群自动驱动，而非手动逐一转换：只需注册到 vCenter 的连接并指定目标虚拟机，平台就会自动传输每块磁盘并将其转换为 Cozystack 的 `VMDisk` 和 `VMInstance`。

{{< note >}}
该迁移属于**冷迁移**：在读取磁盘之前，源虚拟机将被关机，并在你于 vSphere 中重新启动前一直保持关闭状态。请提前规划维护窗口，切勿对无法停机的虚拟机发起导入。
{{< /note >}}

底层引擎为 [Konveyor Forklift](https://github.com/kubev2v/forklift)。你无需直接与它交互——Cozystack 提供面向租户的 API，并在后台代为驱动 Forklift。

## 前置条件

**软件包。** 虚拟机导入功能默认不启用。请在平台配置中同时添加以下三个软件包：

```yaml
bundles:
  enabledPackages:
  - cozystack.forklift-operator
  - cozystack.forklift
  - cozystack.migration-controller
```

**VDDK 镜像。** VMware 的 Virtual Disk Development Kit 属于专有软件，Cozystack 既不能随平台分发也无法提供镜像。持有许可证的运维人员需构建一次镜像，推送到集群可拉取的镜像仓库，并在平台级别指定该镜像地址——请参阅 [构建 VDDK 镜像](#building-the-vddk-image)。

```yaml
vmImport:
  vddkImage: registry.example.com/vddk:8.0.3
```

将其留空也是受支持的状态：此时 vSphere 导入源在创建后就会立刻报告 `Ready=False`（原因为 `VDDKNotConfigured`），而不会等到传输进行到一半时才失败。

**vCenter 账号。** 该账号需要具备清单读取权限以及 Forklift 创建快照和读取磁盘所需的特权。注意，vCenter 会静默忽略未知的特权名称，因此一处拼写错误就可能产生看似正确、实则权限不全的角色。

## 构建 VDDK 镜像

这是一项管理员任务，每个集群只需执行一次。原因在于 Virtual Disk Development Kit 是受许可约束的软件：VMware 仅向注册用户分发，且任何人均不得再分发——这也是 Cozystack 不自带镜像且无法代为镜像的原因。

{{< note >}}
开始前请阅读 VDDK 许可协议。该协议允许为自用构建内部镜像，但不允许将生成的镜像发布到他人可拉取的公开镜像仓库。请将其推送到私有镜像仓库，切勿推送到 Docker Hub。
{{< /note >}}

### 下载工具包

登录 [Broadcom 支持门户](https://support.broadcom.com/)，下载与你的 vSphere 版本匹配的 **Linux 版 Virtual Disk Development Kit**——vSphere 8 对应 8.0.x 版本，vSphere 7 对应 7.0.x 版本。文件名类似 `VMware-vix-disklib-8.0.3-24091160.x86_64.tar.gz`。

版本匹配至关重要：如果工具包版本低于对接的 vCenter，打开磁盘时可能会失败，且该错误会在传输阶段而非连接阶段才暴露出来。

### 构建镜像

该镜像本质上是一个在 `/vddk-lib` 路径下携带工具包的普通文件系统——引擎会将其挂载进传输 Pod 并从中读取库文件。镜像内无需运行任何程序，因此轻量基础镜像即可满足要求：

```dockerfile
FROM registry.access.redhat.com/ubi9/ubi-minimal
USER 1001
COPY vmware-vix-disklib-distrib /vddk-lib
ENTRYPOINT ["/bin/bash"]
```

```bash
tar -xzf VMware-vix-disklib-8.0.3-24091160.x86_64.tar.gz
podman build -t registry.example.com/vddk:8.0.3 .
podman push registry.example.com/vddk:8.0.3
```

请针对 **linux/amd64** 架构构建：传输 Pod 运行在集群的工作节点上，如果在 arm64 笔记本电脑上构建而未显式指定平台，镜像虽然能被拉取，但在执行时会失败。使用 `podman` 或 `docker buildx` 时，请传入 `--platform linux/amd64`。

### 确保集群可以拉取该镜像

私有镜像仓库需要在所有会拉取该镜像的命名空间中配置凭据——包括 Forklift 命名空间以及每个执行导入任务的租户命名空间。请创建拉取 Secret 并在服务账号中引用它，或使用集群中已有的镜像仓库凭据机制。

如果集群无法拉取该镜像，传输任务将永远不会启动，且失败原因只会记录在 Pod 上而非导入任务对象上。因此在首次迁移前值得先验证拉取是否正常：

```bash
kubectl -n cozy-forklift run vddk-pull-check --rm -it --restart=Never \
  --image=registry.example.com/vddk:8.0.3 --command -- ls /vddk-lib
```

### 在平台中指定该镜像

```yaml
vmImport:
  vddkImage: registry.example.com/vddk:8.0.3
```

只有镜像引用会传递给控制器，绝不会传递任何凭据。该配置不属于租户设置，也不会出现在任何面向租户的对象上：决定集群运行哪个镜像是运维人员的职责。

升级工具包时，只需在此处更新镜像标签，下一次导入便会自动使用新镜像。正在运行的导入任务不受影响，因为其传输 Pod 已持有原有副本。

## 首次导入前的检查

以下四项检查如果跳过任何一项，都会导致故障在较晚阶段才出现，且报错信息往往指向错误的方向。

### 存储类必须采用 Immediate 绑定模式

导入任务会在任何虚拟机消费卷之前填充数据，因此 `WaitForFirstConsumer` 存储类会导致死锁：PVC 会一直等待永远不会出现的消费者。导入任务会提前拒绝此类存储类，但由于**集群默认存储类通常是 `WaitForFirstConsumer`**，请显式指定存储类名称：

```bash
kubectl get storageclass
```

选择一个 `VOLUMEBINDINGMODE` 为 `Immediate` 的存储类，并将其填入 `spec.storageClass`。

### 集群必须能够直连 ESXi 宿主机

磁盘数据并不经过 vCenter 中转。VDDK 会按照 vCenter 为该宿主机通告的地址，直接向托管该虚拟机的 ESXi 宿主机建立连接。

该地址必须从工作节点可路由，而且——最容易踩坑的一点——**绝不能落在集群的 Service CIDR 范围内**。落在该网段内的地址会被 Kubernetes 服务路由拦截：数据包永远不会离开节点，导致传输在通过校验后依然失败。

```bash
# The cluster's service network, via the address of the kubernetes service
kubectl get svc -n default kubernetes -o jsonpath='{.spec.clusterIP}'
```

将其与 ESXi 宿主机通告的地址进行比对。如果发生网段重叠，或通告地址本身不可达，请通过 `spec.hosts` 重定向传输——参见下文的 [重定向传输地址](#redirecting-the-transfer)。

### vCenter 用户名必须包含域名

vCenter 要求带有 SSO 域名的完整用户名：应为 `migration@vsphere.local`，而非 `migration`。如果只提供裸账号名，vCenter 会返回 *“Cannot complete login due to an incorrect user name or password”*——与密码错误时的提示完全相同，极易误导排查方向。

### 引擎证书必须保持最新

Forklift 会自动轮换自身的服务端证书并更新 Secret，但不会重启其 Pod。因此，长期运行的部署可能会继续提供与自身已发布 CA 不匹配的证书，导致校验该 CA 的导入控制器拒绝连接。如果导入源始终无法就绪且日志中出现 `certificate signed by unknown authority`，请重启控制器：

```bash
kubectl -n cozy-forklift rollout restart deploy/forklift-controller
```

## 步骤 1：注册导入源

`VMImportSource` 是一个持久连接，可在多次导入任务间复用。凭据直接写在 spec 中——租户在 Cozystack 中无法直接创建 Secret，控制器会自动为其生成供引擎消费的 Secret：

```yaml
apiVersion: forklift.cozystack.io/v1alpha1
kind: VMImportSource
metadata:
  name: vcenter-prod
  namespace: tenant-example
spec:
  type: vsphere
  url: https://vcenter.example.com/sdk
  credentials:
    username: migration@vsphere.local
    password: "..."
    caCert: |
      -----BEGIN CERTIFICATE-----
      ...
      -----END CERTIFICATE-----
```

必须设置 `caCert` 或 `insecureSkipVerify: true` 二者之一。**此处不能使用 SHA-1 指纹（thumbprint）**：指纹仅用于引擎直连 ESXi 宿主机的场景；如果用指纹替代 CA 证书，导入源将一直卡在 `SecretNotValid` 状态。

在控制面板中，该对象位于 *Migration → Sources*，后续也可以在页面中直接编辑——密码轮换和 CA 证书过期更新都无需动用 kubectl。

等待连接测试完成：

```bash
kubectl -n tenant-example get vmimportsource
```

```console
NAME           TYPE      URL                                READY   AGE
vcenter-prod   vsphere   https://vcenter.example.com/sdk    True    45s
```

### 重定向传输地址

当 vCenter 通告的 ESXi 地址无法被集群使用时，请添加覆盖项。每个条目都必须携带独立凭据，因为 ESXi 宿主机自行验证传输连接，而不会沿用 vCenter 会话：

```yaml
spec:
  hosts:
  - id: host-10               # the host's managed-object id
    address: 10.0.30.29       # an address the cluster can actually reach
    credentials:
      username: root
      password: "..."
      insecureSkipVerify: true
```

其中的 host id 必须是虚拟机清单记录中引用的托管对象 ID，而不是主机名。

## 步骤 2：查找要迁移的虚拟机

虚拟机通过其 vSphere 托管对象引用（managed-object reference，如 `vm-1234`）标识，而非显示名称。

**在控制面板中，这一栏是下拉列表。** 在 *Migration → Imports* 页面中选择导入源后，VM 字段会列出该源中的所有虚拟机，并在每台虚拟机名称旁显示其引用 ID（如 `web-01 (vm-1234)`），选择后会自动填入引用值。该列表由平台根据源清单发布并自动刷新；刚刚注册完的导入源在首次刷新完成前可能暂时显示为空列表。

如果直接使用 YAML，请自行查询该引用 ID。在 vSphere 客户端中选中虚拟机时，浏览器 URL 中即可看到该 ID，也可以使用 `govc ls -i` 打印：

```bash
govc ls -i /DC/vm/web-01
```

## 步骤 3：执行导入

`VMImportTask` 是一次性操作，用于指定导入源、目标虚拟机列表以及所有磁盘落地的存储类：

```yaml
apiVersion: forklift.cozystack.io/v1alpha1
kind: VMImportTask
metadata:
  name: import-web-tier
  namespace: tenant-example
spec:
  sourceRef:
    name: vcenter-prod
  storageClass: replicated
  vms:
  - id: vm-1234
    name: web-01
  - id: vm-1235
    name: web-02
```

持续观察任务状态：

```bash
kubectl -n tenant-example get vmimporttask -w
```

```console
NAME              SOURCE         PHASE          AGE
import-web-tier   vcenter-prod   Validating     20s
import-web-tier   vcenter-prod   Transferring   1m
import-web-tier   vcenter-prod   Succeeded      6m
```

每台虚拟机的详细进度（包括每块磁盘的传输百分比）记录在 `status.vms` 中：

```bash
kubectl -n tenant-example get vmimporttask import-web-tier -o jsonpath='{.status.vms}'
```

同一任务中的各台虚拟机相互独立：其中一台失败不会中断其他虚拟机的迁移。

## 步骤 4：查看迁移结果

导入完成后会生成标准的 Cozystack 对象——每块源磁盘对应一个 `VMDisk`，并在此之上创建一个 `VMInstance`：

```bash
kubectl -n tenant-example get vmdisk,vminstance
```

以下三点特性值得了解：

**不会二次拷贝数据。** 传输完成的卷会被直接关联到 `VMInstance` 期望的磁盘上，而不会再执行一次克隆。一台 16 GiB 的虚拟机在导入完成后仅占用 16 GiB 空间。

**导入的虚拟机初始状态为 `Halted`。** 新导入的客户机在启动前通常需要核对网络配置，若自动启动则可能导致网络中出现两台相同的机器。准备就绪后再手动启动：

```bash
kubectl -n tenant-example patch vminstance web-01 --type merge -p '{"spec":{"runStrategy":"Always"}}'
```

**迁移结果独立于任务存在。** 删除 `VMImportTask` 只会清理迁移控制器资源，不会触动已生成的磁盘和虚拟机实例——它们不带有指向该任务的 owner reference。删除导入源仅注销连接，也不会影响任何已导入的资源。

CPU 拓扑、内存和固件设置都会从源虚拟机继承：UEFI 客户机导入后仍为 UEFI 客户机，且 Secure Boot 配置会被保留。

## 迁移检查清单

- [ ] 已启用上述三个软件包，并配置了 `vmImport.vddkImage`
- [ ] 已选择 `volumeBindingMode: Immediate` 的存储类
- [ ] ESXi 传输地址可路由，且未与 Service CIDR 重叠
- [ ] vCenter 用户名包含 SSO 域名
- [ ] 导入源状态报告 `Ready=True`
- [ ] 已规划维护窗口：源虚拟机在传输期间会关机
- [ ] 租户拥有足够的配额容纳导入的磁盘
- [ ] 导入完成后：核对网络配置，再启动虚拟机

## 故障排查

### 导入源一直停留在 `Ready=False` 并报认证错误

首先检查用户名。vCenter 在缺少 SSO 域名时返回的报错与密码错误完全一致。如果账号无误，请确认 `caCert` 中填写的是 CA 证书而非指纹。

### 任务进入 `Transferring` 后因 NBD 错误失败

```console
Unable to connect to vddk data source: nbd_connect_uri: the server has no export named ''
```

这条信息听起来像是缺少磁盘，但几乎总是由 ESXi 宿主机不可达引起的：VDDK 无法连接到 vCenter 通告的地址以建立数据通道。请检查该地址是否与 Service CIDR 冲突，并添加 `spec.hosts` 覆盖配置。

### 进度长时间停留在 0

停滞的传输不会在迁移对象上直接报错。请查看目标命名空间中 PVC 的事件——VDDK 无法连接宿主机的错误只会出现在那里，而不会在其他位置显示。

### 任务失败并报错 `no imported VM was found`

在平台接管之前，引擎创建的虚拟机被其他进程删除了。常见原因是存在第二个控制器同时操作同一批对象——例如从旧版 Cozystack 遗留下来仍在运行的旧版虚拟机接管控制器。请确保集群中仅运行一个控制器实例。

### 导入失败后仍有传输任务在后台运行

失败的传输可能会遗留引擎自身创建的 `DataVolume`，并不断重试。查找标签中包含该失败导入计划的 DataVolume 并将其删除：

```bash
kubectl -n tenant-example get dv -l vmID=vm-1234
```

## 限制

该 API 的首个版本有意保持了精简范围：

- **仅支持 vSphere。** 引擎本身已支持的其他平台（oVirt、OpenStack、OVA、Hyper-V）将在后续逐步加入。
- **仅支持冷迁移。** 暂不提供基于变更块跟踪（CBT）的热迁移；传输期间源虚拟机必须关机。
- **每个任务仅支持单一存储类。** 不会按源数据存储将磁盘拆分到不同存储类。
- **仅接入 Pod 网络。** 导入的 `VMInstance` 默认连接到 Pod 网络；更丰富的网络放置能力将随网络放置设计一并推出。
- **不提供客户机系统转换。** 磁盘按原样复制，客户机保留在 VMware 下原有的驱动。因此，导入的磁盘默认挂载在 SATA 总线上，几乎所有发行版的 initramfs 和 Windows 本身都能直接读取它——虚拟机启动后的后续操作请参阅 [磁盘总线](#disk-bus)。

## 磁盘总线

导入的磁盘默认挂载在 **SATA** 总线上，而不是 virtio。

这并非出于性能偏好，而是为了确保虚拟机能够正常引导。从 VMware 复制出来的客户机只带有原环境下的驱动（通常是 `vmw_pvscsi`），没有 virtio 驱动。如果挂载为 virtio 磁盘，导入本身不会失败，但虚拟机导入后将无法启动：Linux 会卡在 initramfs 中苦等永远不会出现的根设备，而 Windows 会蓝屏报错 `INACCESSIBLE_BOOT_DEVICE`（0x7B）。SATA 控制器驱动几乎内置在每个 Linux initramfs 和 Windows 系统中，因此虚拟机可以像以前一样正常启动。

客户机运行起来后，非常值得切换为 virtio——性能提升相当明显——但必须先确保驱动就位：

- **Linux：** 确认 initramfs 中包含 `virtio_blk`（以及 `virtio_pci`），然后重新生成 initramfs。在 RHEL 系列客户机上运行 `dracut --regenerate-all --force`；在 Debian 系列上运行 `update-initramfs -u -k all`。
- **Windows：** 在做任何更改之前，先安装 [virtio-win](https://github.com/virtio-win/virtio-win-pkg-scripts) 驱动。

随后编辑 `VMInstance`，在磁盘配置中设置 `bus: virtio`。建议先修改一台虚拟机并确认可以正常引导，再推广到其余虚拟机。

唯一例外是拥有超过六块磁盘的虚拟机：SATA 控制器仅提供六个端口，因此第七块及之后的磁盘从一开始就会挂载在 virtio 总线上。只需确保引导盘在客户机自身驱动加载前可读即可，因此 Linux 启动后会自动识别其余磁盘，而 Windows 会在安装 virtio-win 后识别它们。

## 规划说明

导入任务在运行期间大约需要**磁盘大小两倍的可用空间**（目标卷加临时中转空间）。在本地网络环境下，一台 16 GiB 的虚拟机通常几分钟即可完成传输；请按此比例规划更大容量虚拟机的迁移时间，并牢记整个传输窗口期内源虚拟机均处于不可用状态。
