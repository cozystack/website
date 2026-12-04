---
title: Go 类型
description: 使用 Go 类型以编程方式管理 Cozystack 资源
weight: 2
source_digest: sha256:15706b728a3881e214f72d7e68105f1928617c91af17602527c2f64c3bb43378
l10n: mt
translation_review: auto-reviewed
---

## Go 类型

Cozystack 将其 Kubernetes 资源类型发布为 Go 模块，方便你在任意 Go 代码中管理 Cozystack 资源。这些类型可在 [pkg.go.dev/github.com/cozystack/cozystack/api/apps/v1alpha1](https://pkg.go.dev/github.com/cozystack/cozystack/api/apps/v1alpha1) 查看。

## 安装

将该依赖添加到你的 Go 模块中：

```bash
go get github.com/cozystack/cozystack/api/apps/v1alpha1@{{< version-pin "cozystack_tag" >}}
```

## 使用场景

Go 类型适用于以下场景：

- **构建自定义自动化工具**——编写脚本或应用程序，以编程方式部署和管理 Cozystack 资源
- **与外部系统集成**——将 Cozystack 与你自己的 CI/CD 流水线、监控系统或编排工具对接
- **校验配置**——在将资源规范应用到集群之前使用强类型进行校验
- **生成文档**——解析和分析现有的 Cozystack 资源
- **构建控制面板**——为 Cozystack 管理打造自定义 UI

## 可用包

该模块为每种资源类型都提供了独立的 Go 包，你可以在 [pkg.go.dev/github.com/cozystack/cozystack/api/apps/v1alpha1](https://pkg.go.dev/github.com/cozystack/cozystack/api/apps/v1alpha1) 中按具体版本浏览。

### 简单示例

对于基础用法，直接导入指定包即可：

```go
package main

import (
	"fmt"

	"github.com/cozystack/cozystack/api/apps/v1alpha1/vmdisk"
)

func main() {
	// Create a VMDisk source from a named image
	image := vmdisk.SourceImage{Name: "ubuntu"}
	fmt.Printf("Source: %+v\n", image)
}
```

## 综合示例

以下示例演示如何创建并序列化多种 Cozystack 资源类型：

```go
package main

import (
	"encoding/json"
	"fmt"

	"github.com/cozystack/cozystack/api/apps/v1alpha1/postgresql"
	"github.com/cozystack/cozystack/api/apps/v1alpha1/vminstance"
	"github.com/cozystack/cozystack/api/apps/v1alpha1/redis"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/api/resource"
)

func main() {
	// Create a PostgreSQL config with users and databases
	pgConfig := postgresql.Config{
		TypeMeta: metav1.TypeMeta{
			APIVersion: "apps.cozystack.io/v1alpha1",
			Kind:       "Postgres",
		},
		ObjectMeta: metav1.ObjectMeta{
			Name:      "my-app-db",
			Namespace: "tenant-myapp",
		},
		Spec: postgresql.ConfigSpec{
			Replicas: 3,
			Size:     resource.MustParse("50Gi"),
			Version:  postgresql.Version("v18"),
			Users: map[string]postgresql.User{
				"appuser": {
					Password:   "secretpassword",
					Replication: false,
				},
				"readonly": {
					Password: "readonlypass",
				},
			},
			Databases: map[string]postgresql.Database{
				"myapp": {
					Extensions: []string{"pg_trgm", "uuid-ossp"},
					Roles: postgresql.DatabaseRoles{
						Admin:    []string{"appuser"},
						Readonly: []string{"readonly"},
					},
				},
			},
			Backup: postgresql.Backup{
				Enabled:         true,
				DestinationPath: "s3://mybackups/postgres/",
				EndpointURL:     "http://minio:9000",
				RetentionPolicy: "30d",
				S3AccessKey:     "myaccesskey",
				S3SecretKey:     "mysecretkey",
				Schedule:        "0 2 * * * *",
			},
			Quorum: postgresql.Quorum{
				MinSyncReplicas: 1,
				MaxSyncReplicas: 1,
			},
			Postgresql: postgresql.PostgreSQL{
				Parameters: postgresql.PostgreSQLParameters{
					MaxConnections: 200,
				},
			},
		},
	}

	// Marshal to JSON for kubectl apply
	pgJSON, _ := json.MarshalIndent(pgConfig, "", "  ")
	fmt.Println(string(pgJSON))

	// Create a Redis config
	redisConfig := redis.Config{
		TypeMeta: metav1.TypeMeta{
			APIVersion: "apps.cozystack.io/v1alpha1",
			Kind:       "Redis",
		},
		ObjectMeta: metav1.ObjectMeta{
			Name:      "cache",
			Namespace: "tenant-myapp",
		},
		Spec: redis.ConfigSpec{
			Replicas:        2,
			Size:            resource.MustParse("5Gi"),
			Version:         redis.Version("v8"),
			AuthEnabled:     true,
			ResourcesPreset: redis.ResourcesPreset("medium"),
		},
	}

	// Create a VMInstance with disks
	vmConfig := vminstance.Config{
		TypeMeta: metav1.TypeMeta{
			APIVersion: "apps.cozystack.io/v1alpha1",
			Kind:       "VMInstance",
		},
		ObjectMeta: metav1.ObjectMeta{
			Name:      "my-vm",
			Namespace: "tenant-myapp",
		},
		Spec: vminstance.ConfigSpec{
			InstanceType:    "u1.medium",
			InstanceProfile: "ubuntu",
			RunStrategy:     vminstance.RunStrategy("Always"),
			External:        true,
			ExternalMethod:  vminstance.ExternalMethod("PortList"),
			ExternalPorts:   []int{22, 80, 443},
			Resources: vminstance.Resources{
				Cpu:     resource.MustParse("2"),
				Memory:  resource.MustParse("4Gi"),
				Sockets: resource.MustParse("1"),
			},
			Disks: []vminstance.Disk{
				{Bus: "sata", Name: "rootdisk"},
				{Bus: "sata", Name: "datadisk"},
			},
			Subnets: []vminstance.Subnet{
				{Name: "default"},
			},
			SshKeys: []string{
				"ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQ...",
			},
			CloudInit: `#cloud-config
packages:
  - nginx`,
		},
	}
}
```

## 部署资源

创建资源配置后，可以通过以下方式部署：

1. **kubectl**——序列化为 YAML 并应用：
   ```go
   yamlData, _ := json.Marshal(yourConfig)
   // Use YAML marshaling library to convert to YAML
   ```

2. **直接使用 Kubernetes 客户端**——使用 client-go：
   ```go
   import (
     "k8s.io/client-go/kubernetes"
     "k8s.io/apimachinery/pkg/runtime"
   )

   scheme := runtime.NewScheme()
   // Register your types with the scheme
   ```

## 更多资源

- [Go Package 文档](https://pkg.go.dev/github.com/cozystack/cozystack/api/apps/v1alpha1)
- [Cozystack GitHub 仓库](https://github.com/cozystack/cozystack)
- [Kubernetes API 参考](https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.35/)
