---
title: Hetzner Cloud 集群自动扩缩器
linkTitle: Hetzner
description: 在 Hetzner Cloud 中配合 Talos Linux 配置节点自动扩缩容。
weight: 10
source_digest: sha256:07bf85605240d9de692fd41c4f0d09b43b14f49aaf4aed314851ae79e883bd7c
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何在 Hetzner Cloud 中配合 Talos Linux 配置 cluster-autoscaler，实现节点自动扩缩容。

## 前置条件

- 拥有 API 令牌的 Hetzner Cloud 账号
- 已安装 `hcloud` CLI
- 现有的 Talos Kubernetes 集群
- 已配置[网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)和[本地 CCM](/docs/v1.7/operations/multi-location/local-ccm/)

## 步骤 1：在 Hetzner Cloud 中创建 Talos 镜像

Hetzner 不支持直接上传镜像，因此需要借助临时服务器创建快照。

### 1.1 生成 Schematic ID

在 [factory.talos.dev](https://factory.talos.dev) 上创建包含所需扩展的 schematic：

```bash
curl -s -X POST https://factory.talos.dev/schematics \
  -H "Content-Type: application/json" \
  -d '{
    "customization": {
      "systemExtensions": {
        "officialExtensions": [
          "siderolabs/qemu-guest-agent",
          "siderolabs/amd-ucode",
          "siderolabs/amdgpu-firmware",
          "siderolabs/bnx2-bnx2x",
          "siderolabs/drbd",
          "siderolabs/i915-ucode",
          "siderolabs/intel-ice-firmware",
          "siderolabs/intel-ucode",
          "siderolabs/qlogic-firmware",
          "siderolabs/zfs"
        ]
      }
    }
  }'
```

将返回的 `id` 保存为 `SCHEMATIC_ID`。

{{% alert title="注意" color="info" %}}
Hetzner Cloud 必须包含 `siderolabs/qemu-guest-agent`。请根据你的工作负载需求添加其他扩展（如 zfs、drbd 等）。
{{% /alert %}}

### 1.2 配置 hcloud CLI

```bash
export HCLOUD_TOKEN="<your-hetzner-api-token>"
```

### 1.3 创建进入救援模式的临时服务器

```bash
# Create server (without starting)
hcloud server create \
  --name talos-image-builder \
  --type cpx22 \
  --image ubuntu-24.04 \
  --location fsn1 \
  --ssh-key <your-ssh-key-name> \
  --start-after-create=false

# Enable rescue mode and start
hcloud server enable-rescue --type linux64 --ssh-key <your-ssh-key-name> talos-image-builder
hcloud server poweron talos-image-builder
```

### 1.4 将 Talos 镜像写入磁盘

```bash
# Get server IP
SERVER_IP=$(hcloud server ip talos-image-builder)

# SSH into rescue mode and write image
ssh root@$SERVER_IP

# Inside rescue mode:
wget -O- "https://factory.talos.dev/image/${SCHEMATIC_ID}/<talos-version>/hcloud-amd64.raw.xz" \
  | xz -d \
  | dd of=/dev/sda bs=4M status=progress
sync
exit
```

### 1.5 创建快照并清理临时资源

```bash
# Power off and create snapshot
hcloud server poweroff talos-image-builder
hcloud server create-image --type snapshot --description "Talos <talos-version>" talos-image-builder

# Get snapshot ID (save this for later)
hcloud image list --type snapshot

# Delete temporary server
hcloud server delete talos-image-builder
```

## 步骤 2：创建 Hetzner vSwitch（可选但推荐）

创建一个用于节点间通信的私网：

```bash
# Create network
hcloud network create --name cozystack-vswitch --ip-range 10.100.0.0/16

# Add subnet for your region (eu-central covers FSN1, NBG1)
hcloud network add-subnet cozystack-vswitch \
  --type cloud \
  --network-zone eu-central \
  --ip-range 10.100.0.0/24
```

## 步骤 3：创建 Talos 机器配置

在集群仓库中生成工作节点配置文件：

```bash
talm template -t templates/worker.yaml --offline --full > nodes/hetzner.yaml
```

然后按以下要求编辑适用于 Hetzner 工作节点的 `nodes/hetzner.yaml`：

1. 添加 Hetzner 位置元数据（参见[网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)）：
   ```yaml
   machine:
     nodeAnnotations:
       kilo.squat.ai/location: hetzner-cloud
       kilo.squat.ai/persistent-keepalive: "20"
     nodeLabels:
       topology.kubernetes.io/zone: hetzner-cloud
   ```
2. 设置公网 Kubernetes API 端点：
   将 `cluster.controlPlane.endpoint` 修改为**公网** API Server 地址（例如 `https://<public-api-ip>:6443`）。你可以在 kubeconfig 中查到该地址，或通过 Ingress 将其对外发布。
3. 删除自动发现的安装器/网络配置段：
   删除该文件中的 `machine.install` 和 `machine.network` 配置段。
4. 为 kubelet 设置外部云提供商（参见[本地 CCM](/docs/v1.7/operations/multi-location/local-ccm/)）：
   ```yaml
   machine:
     kubelet:
       extraArgs:
         cloud-provider: external
   ```
5. 修正节点 IP 子网探测：
   将 `machine.kubelet.nodeIP.validSubnets` 设置为你的 vSwitch 子网（例如 `10.100.0.0/24`）。
6. （可选）添加镜像仓库镜像源，避免触发 Docker Hub 限流：
   ```yaml
   machine:
     registries:
       mirrors:
         docker.io:
           endpoints:
             - https://mirror.gcr.io
   ```

最终配置至少应包含以下内容：

```yaml
machine:
  nodeAnnotations:
    kilo.squat.ai/location: hetzner-cloud
    kilo.squat.ai/persistent-keepalive: "20"
  nodeLabels:
    topology.kubernetes.io/zone: hetzner-cloud
  kubelet:
    nodeIP:
      validSubnets:
        - 10.100.0.0/24                    # replace with your vSwitch subnet
    extraArgs:
      cloud-provider: external
  registries:
    mirrors:
      docker.io:
        endpoints:
          - https://mirror.gcr.io
cluster:
  controlPlane:
    endpoint: https://<public-api-ip>:6443
```

其他所有设置（集群令牌、CA、扩展等）与生成的模板保持一致即可。

## 步骤 4：创建 Kubernetes Secret

### 4.1 创建包含 Hetzner API 令牌的 Secret

```bash
kubectl -n cozy-cluster-autoscaler-hetzner create secret generic hetzner-credentials \
  --from-literal=token=<your-hetzner-api-token>
```

### 4.2 创建包含 Talos 机器配置的 Secret

机器配置必须经过 base64 编码：

```bash
# Encode your worker.yaml (single line base64)
base64 -w 0 -i worker.yaml -o worker.b64

# Create secret
kubectl -n cozy-cluster-autoscaler-hetzner create secret generic talos-config \
  --from-file=cloud-init=worker.b64
```

## 步骤 5：部署 Cluster Autoscaler

创建 Package 资源：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cluster-autoscaler-hetzner
spec:
  variant: default
  components:
    cluster-autoscaler-hetzner:
      values:
        cluster-autoscaler:
          autoscalingGroups:
            - name: workers-fsn1
              minSize: 0
              maxSize: 10
              instanceType: cpx22
              region: FSN1
          extraEnv:
            HCLOUD_IMAGE: "<snapshot-id>"
            HCLOUD_SSH_KEY: "<ssh-key-name>"
            HCLOUD_NETWORK: "cozystack-vswitch"
            HCLOUD_PUBLIC_IPV4: "true"
            HCLOUD_PUBLIC_IPV6: "false"
          extraEnvSecrets:
            HCLOUD_TOKEN:
              name: hetzner-credentials
              key: token
            HCLOUD_CLOUD_INIT:
              name: talos-config
              key: cloud-init
```

应用配置：
```bash
kubectl apply -f package.yaml
```

## 步骤 6：测试自动扩缩容

创建一个带 Pod 反亲和性的 Deployment 以强制触发扩容：

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: test-autoscaler
spec:
  replicas: 5
  selector:
    matchLabels:
      app: test-autoscaler
  template:
    metadata:
      labels:
        app: test-autoscaler
    spec:
      affinity:
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: test-autoscaler
            topologyKey: kubernetes.io/hostname
      containers:
      - name: nginx
        image: nginx
        resources:
          requests:
            cpu: "100m"
            memory: "128Mi"
```

如果集群节点数少于副本数，自动扩缩器将自动创建新的 Hetzner 服务器。

## 步骤 7：验证

```bash
# Check autoscaler logs
kubectl -n cozy-cluster-autoscaler-hetzner logs \
  deployment/cluster-autoscaler-hetzner-hetzner-cluster-autoscaler -f

# Check nodes
kubectl get nodes -o wide

# Verify node labels and internal IP
kubectl get node <node-name> --show-labels
```

自动扩缩节点的预期结果：
- 内部 IP 来自 vSwitch 网段（例如 10.100.0.2）
- 带有 `kilo.squat.ai/location=hetzner-cloud` 标签

## 配置参考

### 环境变量

| 变量 | 描述 | 是否必填 |
|---|---|---|
| `HCLOUD_TOKEN` | Hetzner API 令牌 | 是 |
| `HCLOUD_IMAGE` | Talos 快照 ID | 是 |
| `HCLOUD_CLOUD_INIT` | 经 Base64 编码的机器配置 | 是 |
| `HCLOUD_NETWORK` | vSwitch 网络名称/ID | 否 |
| `HCLOUD_SSH_KEY` | SSH 密钥名称/ID | 否 |
| `HCLOUD_FIREWALL` | 防火墙名称/ID | 否 |
| `HCLOUD_PUBLIC_IPV4` | 是否分配公网 IPv4 | 否（默认：true） |
| `HCLOUD_PUBLIC_IPV6` | 是否分配公网 IPv6 | 否（默认：false） |

### Hetzner 服务器类型

| 类型 | vCPU | 内存 | 适用场景 |
|---|---|---|---|
| cpx22 | 2 | 4 GB | 小型工作负载 |
| cpx32 | 4 | 8 GB | 通用场景 |
| cpx42 | 8 | 16 GB | 中型工作负载 |
| cpx52 | 16 | 32 GB | 大型工作负载 |
| ccx13 | 2 独享 | 8 GB | CPU 密集型 |
| ccx23 | 4 独享 | 16 GB | CPU 密集型 |
| ccx33 | 8 独享 | 32 GB | CPU 密集型 |
| cax11 | 2 ARM | 4 GB | ARM 工作负载 |
| cax21 | 4 ARM | 8 GB | ARM 工作负载 |

{{% alert title="注意" color="info" %}}
部分旧款服务器类型（如 cpx11、cpx21 等）在某些区域可能已不可用。
{{% /alert %}}

### Hetzner 区域

| 代码 | 位置 |
|---|---|
| FSN1 | 德国法尔肯施泰因（Falkenstein） |
| NBG1 | 德国纽伦堡（Nuremberg） |
| HEL1 | 芬兰赫尔辛基（Helsinki） |
| ASH | 美国阿什本（Ashburn） |
| HIL | 美国希尔斯伯勒（Hillsboro） |

## 故障排查

### 连接远程工作节点进行诊断

Talos 不允许直接向工作节点打开 dashboard。请使用 `talm dashboard` 经由控制平面连接：

```bash
talm dashboard -f nodes/<control-plane>.yaml -n <worker-node-ip>
```

其中 `<control-plane>.yaml` 为控制平面节点配置文件，`<worker-node-ip>` 为远程工作节点的 Kubernetes 内部 IP。

### 节点未加入集群

1. 通过 Hetzner Cloud 控制台查看 VNC 控制台，或执行：
   ```bash
   hcloud server request-console <server-name>
   ```
2. 常见错误：
   - **“unknown keys found during decoding”**：检查 Talos 配置格式。`nodeLabels` 应位于 `machine` 下，`nodeIP` 应位于 `machine.kubelet` 下
   - **“kubelet image is not valid”**：Kubernetes 版本不匹配。请使用与当前 Talos 版本兼容的 kubelet 版本
   - **“failed to load config”**：机器配置存在语法错误

### 节点内部 IP 错误

确认 `machine.kubelet.nodeIP.validSubnets` 已设置为你的 vSwitch 子网：
```yaml
machine:
  kubelet:
    nodeIP:
      validSubnets:
        - 10.100.0.0/24
```

### 未触发扩容

1. 检查自动扩缩器日志中是否存在错误
2. 验证 RBAC 权限（需要 leases 访问权限）
3. 检查是否确实存在处于 Pending 状态的 Pod：
   ```bash
   kubectl get pods --field-selector=status.phase=Pending
   ```

### 镜像仓库限流（403 错误）

在 Talos 配置中添加镜像仓库镜像源：
```yaml
machine:
  registries:
    mirrors:
      docker.io:
        endpoints:
          - https://mirror.gcr.io
      registry.k8s.io:
        endpoints:
          - https://registry.k8s.io
```

### 缩容不生效

自动扩缩器最多会缓存节点信息 30 分钟。请耐心等待或重启自动扩缩器：
```bash
kubectl -n cozy-cluster-autoscaler-hetzner rollout restart \
  deployment cluster-autoscaler-hetzner-hetzner-cluster-autoscaler
```
