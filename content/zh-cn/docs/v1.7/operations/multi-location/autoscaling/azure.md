---
title: Azure 集群自动扩缩器
linkTitle: Azure
description: 在 Azure 中配合 Talos Linux 和 VMSS 配置节点自动扩缩容。
weight: 20
source_digest: sha256:b6f9dab911c8b853e41e64189daad663c8df3e1c12d20cacffcf24c9a7fdd693
l10n: mt
translation_review: auto-reviewed
---

本指南介绍如何在 Azure 中配合 Talos Linux 配置 cluster-autoscaler，实现节点自动扩缩容。

## 前置条件

- 具备 Contributor 权限服务主体（Service Principal）的 Azure 订阅
- 已安装 `az` CLI
- 现有的 Talos Kubernetes 集群
- 已配置[网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)和[本地 CCM](/docs/v1.7/operations/multi-location/local-ccm/)

## 步骤 1：创建 Azure 基础设施

### 1.1 使用服务主体登录

```bash
az login --service-principal \
  --username "<APP_ID>" \
  --password "<PASSWORD>" \
  --tenant "<TENANT_ID>"
```

### 1.2 创建资源组

```bash
az group create \
  --name <resource-group> \
  --location <location>
```

### 1.3 创建 VNet 和子网

```bash
az network vnet create \
  --resource-group <resource-group> \
  --name cozystack-vnet \
  --address-prefix 10.2.0.0/16 \
  --subnet-name workers \
  --subnet-prefix 10.2.0.0/24 \
  --location <location>
```

### 1.4 创建网络安全组（NSG）

```bash
az network nsg create \
  --resource-group <resource-group> \
  --name cozystack-nsg \
  --location <location>

# Allow WireGuard
az network nsg rule create \
  --resource-group <resource-group> \
  --nsg-name cozystack-nsg \
  --name AllowWireGuard \
  --priority 100 \
  --direction Inbound \
  --access Allow \
  --protocol Udp \
  --destination-port-ranges 51820

# Allow Talos API
az network nsg rule create \
  --resource-group <resource-group> \
  --nsg-name cozystack-nsg \
  --name AllowTalosAPI \
  --priority 110 \
  --direction Inbound \
  --access Allow \
  --protocol Tcp \
  --destination-port-ranges 50000

# Associate NSG with subnet
az network vnet subnet update \
  --resource-group <resource-group> \
  --vnet-name cozystack-vnet \
  --name workers \
  --network-security-group cozystack-nsg
```

## 步骤 2：创建 Talos 镜像

### 2.1 生成 Schematic ID

在 [factory.talos.dev](https://factory.talos.dev) 上创建包含所需扩展的 schematic：

```bash
curl -s -X POST https://factory.talos.dev/schematics \
  -H "Content-Type: application/json" \
  -d '{
    "customization": {
      "systemExtensions": {
        "officialExtensions": [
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

### 2.2 从 VHD 创建托管镜像

```bash
# Download Talos Azure image
curl -L -o azure-amd64.raw.xz \
  "https://factory.talos.dev/image/${SCHEMATIC_ID}/<talos-version>/azure-amd64.raw.xz"

# Decompress
xz -d azure-amd64.raw.xz

# Convert to VHD
qemu-img convert -f raw -o subformat=fixed,force_size -O vpc \
  azure-amd64.raw azure-amd64.vhd

# Get VHD size
VHD_SIZE=$(stat -f%z azure-amd64.vhd)  # macOS
# VHD_SIZE=$(stat -c%s azure-amd64.vhd)  # Linux

# Create managed disk for upload
az disk create \
  --resource-group <resource-group> \
  --name talos-<talos-version> \
  --location <location> \
  --upload-type Upload \
  --upload-size-bytes $VHD_SIZE \
  --sku Standard_LRS \
  --os-type Linux \
  --hyper-v-generation V2

# Get SAS URL for upload
SAS_URL=$(az disk grant-access \
  --resource-group <resource-group> \
  --name talos-<talos-version> \
  --access-level Write \
  --duration-in-seconds 3600 \
  --query accessSAS --output tsv)

# Upload VHD
azcopy copy azure-amd64.vhd "$SAS_URL" --blob-type PageBlob

# Revoke access
az disk revoke-access \
  --resource-group <resource-group> \
  --name talos-<talos-version>

# Create managed image from disk
az image create \
  --resource-group <resource-group> \
  --name talos-<talos-version> \
  --location <location> \
  --os-type Linux \
  --hyper-v-generation V2 \
  --source $(az disk show --resource-group <resource-group> \
    --name talos-<talos-version> --query id --output tsv)
```

## 步骤 3：创建适用于 Azure 的 Talos 机器配置

在集群仓库中生成工作节点配置文件：

```bash
talm template -t templates/worker.yaml --offline --full > nodes/azure.yaml
```

然后按以下要求编辑适用于 Azure 工作节点的 `nodes/azure.yaml`：

1. 添加 Azure 位置元数据（参见[网络网格](/docs/v1.7/operations/multi-location/networking-mesh/)）：
   ```yaml
   machine:
     nodeAnnotations:
       kilo.squat.ai/location: azure
       kilo.squat.ai/persistent-keepalive: "20"
     nodeLabels:
       topology.kubernetes.io/zone: azure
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
   将 `machine.kubelet.nodeIP.validSubnets` 设置为自动扩缩节点实际所在的 Azure 子网（例如 `192.168.102.0/23`）。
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
    kilo.squat.ai/location: azure
    kilo.squat.ai/persistent-keepalive: "20"
  nodeLabels:
    topology.kubernetes.io/zone: azure
  kubelet:
    nodeIP:
      validSubnets:
        - 192.168.102.0/23             # replace with your Azure workers subnet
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

## 步骤 4：创建 VMSS（虚拟机规模集）

```bash
IMAGE_ID=$(az image show \
  --resource-group <resource-group> \
  --name talos-<talos-version> \
  --query id --output tsv)

az vmss create \
  --resource-group <resource-group> \
  --name workers \
  --location <location> \
  --orchestration-mode Uniform \
  --image "$IMAGE_ID" \
  --vm-sku Standard_D2s_v3 \
  --instance-count 0 \
  --vnet-name cozystack-vnet \
  --subnet workers \
  --public-ip-per-vm \
  --custom-data nodes/azure.yaml \
  --security-type Standard \
  --admin-username talos \
  --authentication-type ssh \
  --generate-ssh-keys \
  --upgrade-policy-mode Manual

# Enable IP forwarding on VMSS NICs (required for Kilo leader to forward traffic)
az vmss update \
  --resource-group <resource-group> \
  --name workers \
  --set virtualMachineProfile.networkProfile.networkInterfaceConfigurations[0].enableIPForwarding=true
```

{{% alert title="重要" color="warning" %}}
- 必须使用 `--orchestration-mode Uniform`（cluster-autoscaler 要求 Uniform 编排模式）
- 必须使用 `--public-ip-per-vm` 以支持 WireGuard 连通性
- 必须在 VMSS 网卡上启用 IP 转发，以便 Kilo Leader 在 WireGuard 网格与同一子网内的非 Leader 节点之间转发流量
- 检查所在区域的虚拟机配额：`az vm list-usage --location <location>`
- `--custom-data` 用于将 Talos 机器配置传递给新创建的实例
{{% /alert %}}

## 步骤 5：部署 Cluster Autoscaler

创建 Package 资源：

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cluster-autoscaler-azure
spec:
  variant: default
  components:
    cluster-autoscaler-azure:
      values:
        cluster-autoscaler:
          azureClientID: "<APP_ID>"
          azureClientSecret: "<PASSWORD>"
          azureTenantID: "<TENANT_ID>"
          azureSubscriptionID: "<SUBSCRIPTION_ID>"
          azureResourceGroup: "<RESOURCE_GROUP>"
          azureVMType: "vmss"
          autoscalingGroups:
            - name: workers
              minSize: 0
              maxSize: 10
```

应用配置：
```bash
kubectl apply -f package.yaml
```

## 步骤 6：Kilo WireGuard 连通性

Azure 节点位于 NAT 之后，因此其初始 WireGuard 端点为私网 IP。配置了 `persistent-keepalive`（已在步骤 3 的机器配置中包含）后，Kilo 会通过 WireGuard 内置的 NAT 穿透机制自动处理该场景。

具体工作流程如下：
1. Azure 节点向本地机房的 Leader（具有公网 IP）发起 WireGuard 握手
2. `persistent-keepalive` 定期发送保活数据包，维持 NAT 映射
3. 本地机房的 Kilo Leader 通过 WireGuard 发现 Azure 节点的真实公网端点
4. Kilo 记录该公网端点并将其用于后续通信

{{% alert title="注意" color="info" %}}
无需手动添加 `force-endpoint` 注解。机器配置中的 `kilo.squat.ai/persistent-keepalive: "20"` 注解已足以让 Kilo 自动发现 NAT 端点。如果缺少该注解，Kilo 的 NAT 穿透机制将被禁用，隧道将无法稳定建立。
{{% /alert %}}

## 测试

### 手动扩缩容测试

```bash
# Scale up
az vmss scale --resource-group <resource-group> --name workers --new-capacity 1

# Check node joined
kubectl get nodes -o wide

# Check WireGuard tunnel
kubectl logs -n cozy-kilo <kilo-pod-on-azure-node>

# Scale down
az vmss scale --resource-group <resource-group> --name workers --new-capacity 0
```

### 自动扩缩器测试

部署一个工作负载以触发自动扩缩容：

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: test-azure-autoscale
spec:
  replicas: 3
  selector:
    matchLabels:
      app: test-azure
  template:
    metadata:
      labels:
        app: test-azure
    spec:
      nodeSelector:
        topology.kubernetes.io/zone: azure
      containers:
        - name: pause
          image: registry.k8s.io/pause:3.9
          resources:
            requests:
              cpu: "500m"
              memory: "512Mi"
```

## 故障排查

### 连接远程工作节点进行诊断

你可以在 Azure 门户中使用 **Serial console** 调试 Azure 工作节点：
进入目标 VMSS 实例 → **Support + troubleshooting** → **Serial console**。
无需网络连通即可直接查看节点的控制台输出。

或者，使用 `talm dashboard` 经由控制平面连接：

```bash
talm dashboard -f nodes/<control-plane>.yaml -n <worker-node-ip>
```

其中 `<control-plane>.yaml` 为控制平面节点配置文件，`<worker-node-ip>` 为远程工作节点的 Kubernetes 内部 IP。

### 节点卡在维护模式

如果在串行控制台中看到以下消息：

```
[talos]  talosctl apply-config --insecure --nodes 10.2.0.5 --file <config.yaml>
[talos] or apply configuration using talosctl interactive installer:
[talos]  talosctl apply-config --insecure --nodes 10.2.0.5 --mode=interactive
```

这说明机器配置未被加载或配置无效。常见原因包括：

- **Kubernetes 版本不受支持**：配置中的 `kubelet` 镜像版本与当前 Talos 版本不兼容
- **配置格式错误**：YAML 语法错误或字段值无效
- **customData 未生效**：VMSS 实例是在更新配置之前创建的

要排查具体原因，可通过 Talos API 手动应用配置（NSG 必须开放 50000 端口）：

```bash
talosctl apply-config --insecure --nodes <node-public-ip> --file nodes/azure.yaml
```

如果配置被拒绝，错误信息会指出需要修复的问题。

为新建 VMSS 实例更新机器配置：

```bash
az vmss update \
  --resource-group <resource-group> \
  --name workers \
  --custom-data @nodes/azure.yaml
```

更新完成后，删除现有实例以便使用新配置重新创建：

```bash
az vmss delete-instances \
  --resource-group <resource-group> \
  --name workers \
  --instance-ids "*"
```

{{% alert title="警告" color="warning" %}}
Azure 不支持从 VMSS 读回 `customData`——只能写入。请务必将机器配置文件（`nodes/azure.yaml`）纳入版本控制作为唯一事实来源。
{{% /alert %}}

### 节点未加入集群
- 检查 Azure 环境能否访问 Talos 机器配置中的控制平面端点
- 确认 NSG 规则允许访问 6443 端口的出站流量
- 确认 NSG 规则允许访问 50000 端口（Talos API）的入站流量以便调试
- 检查 VMSS 实例置备状态：`az vmss list-instances --resource-group <resource-group> --name workers`

### 非 Leader 节点不可达（`kubectl logs`/`exec` 超时）

如果 `kubectl logs` 或 `kubectl exec` 对 Kilo Leader 节点正常，但对同一 Azure 子网内的其他所有节点均超时：

1. **确认 VMSS 已启用 IP 转发**：
   ```bash
   az vmss show --resource-group <resource-group> --name workers \
     --query "virtualMachineProfile.networkProfile.networkInterfaceConfigurations[0].enableIPForwarding"
   ```
   若返回 `false`，请启用并将其应用到现有实例：
   ```bash
   az vmss update --resource-group <resource-group> --name workers \
     --set virtualMachineProfile.networkProfile.networkInterfaceConfigurations[0].enableIPForwarding=true
   az vmss update-instances --resource-group <resource-group> --name workers --instance-ids "*"
   ```

2. **从 Leader 节点测试回程路径**：
   ```bash
   # This should work (same subnet, direct)
   kubectl exec -n cozy-kilo <leader-kilo-pod> -- ping -c 2 <non-leader-ip>
   ```

### 虚拟机配额错误
- 检查配额：`az vm list-usage --location <location>`
- 通过 Azure 门户申请提升配额
- 改用具备可用配额的其他虚拟机系列

### SkuNotAvailable 错误
- 某些虚拟机规格在特定区域可能存在容量限制
- 尝试其他虚拟机规格：`az vm list-skus --location <location> --size <prefix>`
