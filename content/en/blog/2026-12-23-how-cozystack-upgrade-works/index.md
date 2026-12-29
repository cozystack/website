---
title: "Upgrading a cloud platform and all its applications with one command: a practical guide to Cozystack upgrades"
slug: how-cozystack-upgrade-works
date: 2026-12-23
author: "Timur Tukaev"
description: "The Cozystack upgrade mechanism, from the installer to Flux and numbered migrations, walked through on a live upgrade of a production cluster from 1.7.1 to 1.8.0."
images:
  - "social-card.png"
---

{{< figure src="social-card.png" alt="Upgrading Cozystack to 1.8 in production: one command, 121 HelmReleases, no virtual machine restarts" width="720" >}}

We maintain Cozystack, and we upgraded our own production cluster from 1.7.1 to 1.8.0 while recording the whole process: every command and its output, terminal recordings, and the state of the platform every 16 seconds. Three commands started the upgrade. In 34 minutes, without the administrator, the platform ran four data migrations and brought all of its HelmReleases to the Ready status, respecting the 705 dependencies between them, and none of the standalone virtual machines in the tenants rebooted. This post explains how the upgrade mechanism works, what an administrator does before and after the upgrade, and where we had to step in, and it ends with a checklist and a cluster health check script you can run yourself.

## Why the upgrade mechanism matters

A cloud platform bundles dozens of systems, and each of them has its own release cycle. Upgrading networking, storage, virtualization, managed databases, monitoring, and customer Kubernetes clusters by hand means knowing which component goes first, which ones depend on each other, whose data format changes in this release, and what happens to the virtual machines that customers are running.

Cozystack, an open source platform for building clouds on Kubernetes, is upgraded with one `helm upgrade` command. This post explains what happens after an administrator runs that command, why one command is enough to upgrade the whole platform, and which work the command does not replace. The example comes from practice. On December 23, 2026, we upgraded the Ænix workshop cluster from Cozystack 1.7.1 to 1.8.0, logged every command with its output, and recorded the terminal. The cluster runs our test environments, training labs, and several websites of different projects, including damn.academy, a free learning platform, so we also measured how available they stayed during the upgrade.

The version numbers are not the point. Every later Cozystack release is upgraded the same way; only the list of migrations and the upgrade guide change.

## How the platform is put together, from an upgrade's point of view

To see why one command is enough, you need to know which objects make up an installed Cozystack.

### The management cluster, tenants, and tenant clusters

Cozystack is installed into a single Kubernetes cluster, called the management cluster. Platform users work in tenants. A tenant is an isolated space for a customer or a team, with its own quotas, users, and applications; technically, it is a Kubernetes namespace named `tenant-<name>`. The applications a user orders in a tenant (databases, virtual machines, Kubernetes clusters) also run inside the management cluster.

A tenant Kubernetes cluster has two parts. Its control plane runs as pods in the management cluster, managed by Kamaji, an operator that runs Kubernetes control planes as ordinary workloads. Its worker nodes are KubeVirt virtual machines, created and replaced by Cluster API, the Kubernetes project for managing cluster machines. Machines of one kind form a worker pool, and if a new machine does not become a node within a set time, MachineHealthCheck, the Cluster API component that watches machine health, deletes it. A machine template says which image and which resources each machine in the pool gets. When the template of a pool changes, Cluster API replaces all of its machines one at a time: it creates a new machine, waits until it becomes a node in the Ready status, and only then removes an old one. This one-by-one replacement of a pool's machines is called a rollout.

### Packages, charts, and Flux

Platform components are packaged as Helm charts. Helm is the package manager for Kubernetes; a chart is the templated resources of one component plus its default settings, and an installed copy of a chart is called a Helm release. Flux installs and upgrades the charts. Flux is a set of Kubernetes controllers that keep comparing the desired state of the cluster with the actual one and move the actual state towards the desired one. Flux describes each Helm release with a HelmRelease resource, which names the chart, its settings, and the releases it has to wait for.

On top of Flux, Cozystack adds its own objects, and together they form a chain.

### The chain from the installer to the components

The chain starts with the installer: the Helm release `cozystack`, from the chart `cozy-installer`, in the namespace `cozy-system`. The installer is small. It deploys the Cozystack operator, a controller that watches platform objects and brings the cluster in line with them, and it tells the operator where to get everything else. That source is the OCI artifact `cozystack-packages`, an archive in a container registry that holds the charts of every component in the release. The installer chart's default values point to the artifact by digest, not by tag: installer 1.7.1 pointed to `sha256:c8c1f8af…`, and 1.8.0 points to `sha256:1b02bdfa…`. The installer version therefore pins the version of every platform component, and a Cozystack release is a single immutable artifact.

Every time the operator starts, it installs its own custom resource definitions (CRDs, which teach Kubernetes about new object types) and Flux itself, and then writes the artifact reference into the platform source, a Flux `OCIRepository` named `cozystack-platform`.

The platform is divided into packages. A package is one part of the platform, such as networking, storage, KubeVirt, or monitoring, together with all of its charts. A PackageSource resource describes a package: its components, the order in which they are installed, and the packages it depends on. For example, the PackageSource `cozystack.kubevirt` lists three components, `kubevirt-operator`, `kubevirt`, and `kubevirt-instancetypes`, which are installed in that order and only after the networking package and the Prometheus CRDs are Ready. An installed instance of a package is a separate resource, a Package.

The main instance, the Package `cozystack.cozystack-platform`, is created when the platform is installed and holds the settings of a particular cluster: the platform variant (`isp-full` on the workshop cluster, the full set of components for a service provider), the pod and service address ranges, the domain, and the packages that are switched on or off. Administrators change platform settings in this object, and it has no version field: the installer decides the version of the whole platform.

From this Package, the operator installs the platform chart, which does two things. First it runs the migrations described below, and then, according to the variant, it creates the descriptions and instances of the other packages. The workshop cluster has 118 PackageSources and 90 Packages in total; there are more descriptions than instances because the variant switches some packages off. The operator turns each component of each package into its own HelmRelease and copies the dependencies from the description, so the three KubeVirt components became three HelmReleases, and the packages on the workshop cluster produced 103 HelmReleases. The applications that users ordered are HelmReleases too. The Cozystack API, through which the dashboard and users order applications, creates them from charts in the same artifact; on our cluster there are 98 such HelmReleases. Administrators installed another 13 HelmReleases separately, outside of packages. Across all 214 active HelmReleases there are 705 dependencies of the form "release A is upgraded only after release B is Ready". The Flux Helm controller walks this graph on its own: it upgrades a release once everything it depends on is Ready, and it retries a failed attempt every 30 seconds.

### Migrations

Some changes cannot be expressed as a new chart: moving resources to a new API version, moving passwords to a different store, deleting obsolete CRDs. Migrations make these changes: scripts numbered in order since the first release of the platform. Release 1.8 adds migrations 61 through 64. The number of the first migration the cluster has not run yet is stored in the ConfigMap `cozystack-version` (a ConfigMap is a Kubernetes object for small pieces of configuration) in the `cozy-system` namespace. Each release has its own target number, and before installing or upgrading the platform chart, Helm runs a hook: a task that Helm runs before it changes the resources of a chart. The hook is the Job `cozystack-migration-hook`; a Kubernetes Job is a pod that does its work once and exits. The Job runs every migration from the stored number up to the target in order, and each migration writes the number of the next one into the ConfigMap when it finishes. If the Job fails, the platform's Helm release is not upgraded, Flux retries, and the new Job continues from the first migration that has not run, not from the beginning.

The number in the ConfigMap protects against two mistakes. If it already equals or exceeds the target, the hook is not created at all, so a repeated `helm upgrade` to the same version does not run any migration twice. If the ConfigMap is gone, the platform chart treats the cluster as new and creates the ConfigMap with the target number straight away, which skips every migration. The ConfigMap must not be lost, and before an upgrade it gets a protective annotation (a service marker on the object), covered in the section on the upgrade commands.

The hook runs migrations only on the `isp-*` variants. On the `default` variant it is switched off, and administrators perform the migration steps themselves before the upgrade, by running the scripts `/migrations/<N>` from the release's `platform-migrations` image with cluster-admin credentials; the upgrade guide says which of them are required. This command shows the variant of a cluster:

```bash
kubectl get packages.cozystack.io cozystack.cozystack-platform -o jsonpath='{.spec.variant}'
```

### The whole chain

Each link of the chain follows from the previous one. The installer points to the artifact, the operator writes the reference into the platform source, the platform chart runs the migrations and lays out the packages, the operator turns package components into HelmReleases, and Flux upgrades them in dependency order. The administrator changes the first link, and the rest follow.

## What happens after helm upgrade

The next sections cover how to prepare a cluster, which commands to run, and the problems we hit along the way. This section shows how the chain from the previous section played out on the workshop cluster. The timeline comes from the operator and migration hook logs and from our script that recorded the number of Ready HelmReleases, the operator version, and the migration number roughly every 16 seconds. Times are in UTC. The management cluster has six nodes running Talos Linux 1.12.6 with Kubernetes 1.34.3, 108 namespaces, and 15 tenant Kubernetes clusters.

At 03:38:47, `helm upgrade` upgraded the installer and finished 11 seconds later. It replaced the operator Deployment and the artifact reference; the operator and Flux did everything else.

{{< figure src="helm-upgrade.gif" alt="Terminal: helm upgrade of the installer to 1.8.0 finishing in 11 seconds, followed by the start of operator v1.8.0" width="720" >}}

At 03:39:01, operator v1.8.0 started and, within one second, updated its CRDs, the Flux components, and the reference in the platform source. Flux picked up the new artifact immediately and started upgrading the platform chart at 03:39:06, before the new operator won leader election at 03:39:18 and began reconciling packages.

At 03:39:08, Helm created the migration Job. The Job's container started at 03:39:34, once the image had been pulled, read 61 from the ConfigMap, and ran migrations 61 through 64. Migration 61 stopped the Strimzi Kafka operator and moved all of its objects to the `kafka.strimzi.io/v1` API. The cluster had no Kafka clusters, but three namespaces stuck in deletion still held KafkaTopic objects, and the migration converted those too. Migration 62 handed three volume snapshot CRDs over to the snapshot-controller chart, and deleted three group snapshot CRDs, which in 1.7 existed only as `v1alpha1` and held no objects, recreating them as `v1beta2`. Migration 63 changed nothing: it only logged the tenant Kubernetes clusters that have no etcd of their own and keep their data in the tenant's shared etcd. Migration 64 moved the passwords of every PostgreSQL database into Secret objects that the platform now owns, and started a separate Job that finishes the move for each database once its chart is upgraded.

At 03:40:39, the last migration wrote 65, and the Job completed at 03:40:42. The migrations took 65 seconds, and the whole Job, including the image pull, took 94. What matters to an administrator is that migrations change existing platform data: its format, its API version, and where it is stored. A new chart version cannot do that, so each migration runs once, before the packages are upgraded.

Right after that, the platform chart updated the package descriptions, and the HelmReleases started upgrading in a wave. At 03:40:56, the rollout of worker pools in tenant Kubernetes clusters began: release 1.8 changes the machine template of worker nodes by adding labels to their disks, and also upgrades the operating system on pools without a pinned Talos version, so each pool replaces all of its machines once. At 03:41:23, the number of HelmReleases not in the Ready status reached its maximum for the whole upgrade: 114 of 214. Five seconds later Cilium and Kube-OVN, the two networking components of the management cluster, started upgrading. After that the number of HelmReleases not in Ready mostly went down, and at 04:12:32, 34 minutes after `helm upgrade`, all of them were Ready except one: the HelmRelease of cozyai, a separately installed application, had stopped upgrading on December 10, was broken before the upgrade, and stayed broken after it. All HelmReleases being Ready does not mean the worker pool rollouts are finished; you watch those separately, with `kubectl get machinedeployments -A`.

{{< figure src="hr-convergence-en.png" alt="Chart: the number of HelmReleases not Ready, by minute since helm upgrade, peaking at 114 in the third minute and reaching zero in the 34th; marks underneath show failed checks of two websites" width="720" >}}

The marks under the chart are checks of the two websites that got no response; the section on the upgrade commands explains them.

## Preparation: what to do before the upgrade

The upgrade itself takes three commands, but the preparation decides how it goes. We split the preparation into seven steps, and each step has its own set of checks.

### Read the upgrade guide for every minor release

For each minor release, the Cozystack documentation has an upgrade guide, such as [Upgrading from v1.7 to v1.8](https://cozystack.io/docs/v1.8/operations/cluster/upgrade-to-v1.8/). It lists what will change in a running cluster and what needs to be done in advance. Read it before you start: the platform checks some conditions itself and will not start the upgrade until they hold, while some changes cannot be undone once the upgrade has started. Minor releases go in order: a cluster on 1.6 is upgraded to 1.7 first and only then to 1.8.

Before an upgrade to 1.8, the guide requires that the management cluster runs Kubernetes 1.33 or later, every Kafka cluster runs in KRaft mode (without ZooKeeper), no PostgreSQL database grants a user `createRole`, Keycloak with field encryption enabled has `encryption.deksetSecretName` set, and the nodes have room for the rollout of every worker pool.

Two items in the guide are easy to miss. The first is the `default` variant mentioned above, where migrations are run by hand. The second concerns patch releases: a cluster on 1.7.1 that moves to 1.8.0 also receives the changes from 1.7.2 through 1.7.4. On our cluster, this meant that every PostgreSQL instance would take another 750m of its tenant's `limits.cpu` quota, three quarters of a core, for a new backup sidecar.

We turned every requirement in the guide into a command. For example, this one finds databases that grant a user `createRole`:

```bash
kubectl get postgreses.apps.cozystack.io -A -o json | jq -r '.items[]
  | select([.spec.users // {} | .[] | .createRole? // false] | any)
  | "\(.metadata.namespace)/\(.metadata.name)"'
```

The platform had no Kafka clusters, no database used `createRole`, Keycloak field encryption was off (it is also off by default in 1.8), and every tenant with PostgreSQL had enough CPU quota for the extra sidecars.

### Check cluster health and save the result for comparison

If you do not check the cluster before the upgrade, every problem you find afterwards raises a question: did the upgrade cause it, or was it there before? The answer decides where to look for the cause, and if the cluster was not checked in advance, finding the answer can take hours. So before the upgrade we ran a full health check and saved its output, and after the upgrade we ran the same check again and compared the results.

The check is a Bash script, printed in full at the end of this post. It goes through 17 sections, from nodes, the control plane, and etcd to packages, HelmReleases, networking, storage, virtual machines, tenant Kubernetes clusters, monitoring, and backups. Each section prints what it collected and a line `RESULT <section>: OK` or `FAIL`.

In a large cluster something is always broken: one environment is waiting for its owner, another has its virtual machines stopped, a third has been deleting itself for a week. To keep such old problems from hiding new ones, the script reads a file of known failures. It holds one regular expression per line, with a comment above each one giving the reason and the date. The script marks matching failures as `ALLOWED`, and the section passes. The file forces you to look into every problem before the upgrade, and that review turns up things that would otherwise go unnoticed.

The first run showed a critical `KubePersistentVolumeFillingUp` alert in `tenant-root`: the volumes of the long-term metrics store were 94% full and the log volumes 80% full. The upgrade restarts the metrics and log stores, and we did not want them to start on nearly full volumes, so before the upgrade we grew the volumes to 20 GiB through the Monitoring application. The second finding was four demo tenants whose worker nodes had all been stopped since December 11; the step "Decide what should not be upgraded now" covers them.

{{< figure src="healthcheck-before.gif" alt="Terminal: the health check before the upgrade, 17 sections, every RESULT OK, zero failed" width="720" >}}

In the last run before the upgrade, the check found no new failures in any of the 17 sections, and we saved its output to compare with the result after the upgrade.

### Work out the room needed for worker rollouts

During a rollout, each pool needs one extra machine, and that machine needs memory on the management cluster nodes and quota in its tenant. Memory requests are the memory pods reserve on a node when they start, and the scheduler, the Kubernetes component that picks a node for each pod, places a pod only where its request fits. This step took most of the preparation. Pod memory requests took 82 to 96% of node memory, so we deleted the tenant of a finished project and stopped seven namespaces of demo environments, in the way described in the step "Decide what should not be upgraded now". After that, requests took 47 to 79% of node memory, and about 140 GiB was free.

A tenant's quota needs headroom for the largest machine in its pool. The tenant `tenant-tainted` had 1884Mi of memory left under its limit, while a new machine needs 4364Mi, so during the upgrade Kubernetes rejected that machine's pod with an `exceeded quota` error. Raising the quota in the Tenant application beforehand is enough; we raised it during the upgrade with this command:

```bash
kubectl -n tenant-root patch tenants.apps.cozystack.io tainted --type merge \
  -p '{"spec":{"resourceQuotas":{"memory":"40Gi","cpu":"60"}}}'
```

Another check in this step concerns replica spreading. In 1.8, the replicas of vmstorage, vmselect, Alertmanager, Redis, Valkey, etcd members, and SeaweedFS masters must run on different nodes: the spread constraint uses `whenUnsatisfiable: DoNotSchedule`, and if no suitable node exists, the scheduler does not start the pod. If two replicas already share a node and their local volumes live on that node, one of them stays Pending after the upgrade, which means it does not run. The 1.8 upgrade guide gives a command that finds such pairs and explains how to move a replica; on our cluster all replicas were already on different nodes.

### Find manual edits to platform objects

An upgrade brings every object the platform manages to the form set by the charts of the new release, so a manual edit to such an object is lost after the upgrade. On the workshop cluster this happened to the Cluster API provider for KubeVirt. On 1.7.1 the controller ran short of memory, and at some point its limit had been raised to 1Gi by hand. The 1.8.0 chart set 256Mi again, and during the upgrade the kernel started killing the controller for running out of memory (OOMKilled); the section on the upgrade commands describes the result. Record every such edit before the upgrade, then check it and reapply it afterwards, or, better, move it into the package settings if the chart has a setting for it. The export from the next step helps you find such edits: compare the live objects with what the chart renders, for example with the output of `helm get manifest`.

### Take backups

Before the upgrade we took two backups. The first is a YAML export of every Cozystack object (packages, sources, HelmReleases, and tenant applications), without Secret objects. It takes 3 MB and shows how every application was configured on 1.7.1. The second is a Velero backup; Velero is the Kubernetes backup system that ships with the platform. It contains 21,193 cluster objects, finished without errors, and is kept for 30 days. Volume data is not part of it; the backups of the applications themselves protect that. This resource creates the backup:

```yaml
apiVersion: velero.io/v1
kind: Backup
metadata:
  name: pre-upgrade-1-8-0
  namespace: cozy-velero
spec:
  includedNamespaces: ["*"]
  includeClusterResources: true
  snapshotVolumes: false
  storageLocation: cozy-default
  ttl: 720h0m0s
```

Before an upgrade you also take a snapshot of the management cluster's etcd, the database where Kubernetes keeps all of its objects. On Talos Linux, the command `talosctl -n <control plane node> etcd snapshot etcd-before.db` takes it, using a talosconfig file with access to the nodes. This snapshot is the only way to return the management cluster to its state before the upgrade, because some 1.8 changes are one-way: Keycloak 26.8 and LINSTOR 1.35 migrate their databases to a new schema, and Cluster API moves the storage of its objects to the `v1beta2` API version, after which the previous version can no longer be used.

### Decide what should not be upgraded now

An upgrade touches everything that runs in the cluster, including environments nobody needs right now. If such an environment's worker pool is stopped, the rollout creates new machines and so starts the environment again. Four demo tenants on our cluster were in that state, and the rollout would have started machines in them that need about 92 GiB of memory in total.

Turning the virtual machines off is not enough: Flux would still upgrade the tenant's HelmRelease, and the new machine template would start the pool again. So our script that stops a tenant first suspends its HelmRelease (`spec.suspend: true`). The Cozystack operator preserves this field when it reconciles, and Flux does not upgrade a suspended release. The script then puts the CloudNativePG databases (CloudNativePG is the PostgreSQL operator) into hibernation, halts the virtual machines, scales the Kamaji control planes and every Deployment and StatefulSet in the tenant to zero, and writes the previous state to a file, leaving the volumes in place. Such a tenant moves to the new charts later, when the second script starts it and restores its previous state; both scripts, [tenants-stop.sh](tenants-stop.sh) and [tenants-start.sh](tenants-start.sh), are attached to this post and need `kubectl` and `python3`. Besides these four tenants, we stopped seven namespaces of demo environments in the same way to free memory, so 11 tenants stayed off during the upgrade.

This approach has a consequence to plan for: migrations that work with applications will find the databases of stopped tenants not in the Ready status. Migration 64, which moves PostgreSQL passwords, starts a separate Job for this; the Job waits up to 30 minutes for the databases and skips the ones that do not become Ready in that time; their old passwords keep working, and the move is postponed. On our cluster the Job skipped 11 databases of stopped tenants and listed them in its log. For such databases the platform raises the `CredentialsMigrationIncomplete` alert, and after the tenants are started the password move Job has to run again: delete it and reapply its manifest from the migration 64 script, as the comment in that script describes.

### Find data on worker nodes' local disks

The 1.8 upgrade guide warns that a pool rollout loses anything stored only on a worker node's local disk. We skipped this check, and it cost one service its data. The damn.academy feedback service kept its SQLite database and the daily copies of it in a directory on a worker node's disk (a `hostPath` volume) and was pinned to that node with `nodeSelector`, so it could only run there. During the rollout, Cluster API replaced the node with a new machine; the pod pinned to the old node stayed Pending, and the database disappeared with the old machine's disk. We pinned the service to the new node. An export of the database taken about 30 hours before the upgrade survived; the feedback that came in after it was lost.

One command finds such pods. Run it in every tenant Kubernetes cluster; a cluster's kubeconfig is in the management cluster, in the Secret `kubernetes-<name>-admin-kubeconfig`. `emptyDir` volumes and local volumes without replication disappear with a replaced node in the same way. Before the upgrade, move every pod with data that the command finds to a PersistentVolumeClaim, a volume from the platform's storage, or move its data off the node:

```bash
kubectl get pods -A -o json | jq -r '.items[]
  | select(.metadata.namespace | test("^(kube-system|cozy-)") | not)
  | select(([.spec.volumes[]? | select(.hostPath)] | length > 0)
           or (.spec.nodeSelector["kubernetes.io/hostname"] != null))
  | "\(.metadata.namespace)/\(.metadata.name) hostPath=\([.spec.volumes[]? | .hostPath.path // empty] | join(",")) node=\(.spec.nodeSelector["kubernetes.io/hostname"] // "-")"'
```

## The upgrade: three commands and monitoring

All commands in this post run on the administrator's workstation, which has `kubectl`, `helm`, and `jq` installed and a kubeconfig with cluster-admin rights on the management cluster; commands for tenant clusters run with that cluster's kubeconfig. First, save the current installer values and check that the ConfigMap with the migration number exists. The second command prints the number of the first migration the cluster has not run yet, which is 61 on 1.7.1:

```bash
helm get values cozystack -n cozy-system -o yaml > installer-values-before.yaml
kubectl get configmap -n cozy-system cozystack-version -o jsonpath='{.data.version}'
```

Then the same workstation runs the three commands of the upgrade itself. The first two put the `helm.sh/resource-policy=keep` annotation on the `cozy-system` namespace and on the `cozystack-version` ConfigMap. The annotation stops Helm from deleting the object it is set on. Without it, an upgrade or removal of the installer release can make Helm delete `cozy-system` with everything in it, and losing the ConfigMap, as described above, skips every migration. Newer installer charts set the annotation themselves, but a cluster installed by an older installer may not have it, so the documentation requires setting it before every upgrade.

```bash
kubectl annotate namespace cozy-system helm.sh/resource-policy=keep --overwrite
kubectl annotate configmap -n cozy-system cozystack-version helm.sh/resource-policy=keep --overwrite
helm upgrade cozystack oci://ghcr.io/cozystack/cozystack/cozy-installer \
  --version 1.8.0 --namespace cozy-system
```

Do not add `--reuse-values` to the last command. The artifact reference lives in the chart values, and with that flag the operator would keep pointing to the artifact of the old release. If the installer was set up with custom values, such as a registry mirror, pass them again with `--set` or a values file.

While the platform upgraded, we watched four things. `kubectl logs -n cozy-system deploy/cozystack-operator -f` shows the operator log, and `kubectl logs -n cozy-system job/cozystack-migration-hook -f` shows the migration log. Our script counted HelmReleases not in the Ready status with `kubectl get hr -A --no-headers | grep -vc True`, and an availability script requested damn.academy, sankofa.black, Grafana, and the platform dashboard about every five seconds, logging the response code and time.

From 03:37:41 to 04:44:02, each address was checked 736 times. Grafana and the dashboard answered every check. sankofa.black did not respond to 16 checks; damn.academy did not respond to 16 and returned 503 (service unavailable) to another 7. The failures fell into four short windows: 03:40:56–03:41:57, 03:43:31–03:44:33, 03:49:34–03:50:31, and 04:01:46–04:02:38, and the longest outage lasted about 50 seconds. Both websites run in the Kubernetes cluster of the tenant `tenant-sankofa`, and all four windows coincided with that cluster's upgrade. At 03:40:56 the upgrade recreated its control plane pods and created the first new worker machine; at 03:43 that machine started; the last two windows fell on the replacement of the second worker. Grafana and the dashboard run as pods in the management cluster itself, so the tenant cluster's upgrade did not affect them. If websites in tenant clusters must stay up without interruption, run the upgrade in a maintenance window and keep the ingress (the proxy that receives requests to the websites) and the applications themselves in at least two replicas on different worker nodes.

Three problems during the upgrade needed intervention. The first was the Cluster API provider for KubeVirt mentioned earlier (`capk-controller-manager`). In 1.8.0 it starts with a 256Mi memory limit, and during the pool rollouts it needed 375Mi. The kernel killed it for running out of memory on every start, so new worker nodes never got the ID of their machine (`providerID`), and after 10 minutes MachineHealthCheck deleted them as failed to start. We raised the limit to 1Gi again in the `InfrastructureProvider kubevirt` resource, and 14 minutes later every HelmRelease was Ready. Until the chart is fixed, run this command right after `helm upgrade`:

```bash
kubectl -n cozy-cluster-api patch infrastructureprovider kubevirt --type json -p '[
  {"op":"replace","path":"/spec/deployment/containers/0/resources/limits/memory","value":"1Gi"},
  {"op":"replace","path":"/spec/deployment/containers/0/resources/requests/memory","value":"256Mi"}]'
```

The same bug appeared during the upgrade to 1.7 and is tracked in [cozystack#5439](https://github.com/cozystack/cozystack/issues/5439). The second problem was the quota shortage in `tenant-tainted`, described in the preparation section. The third concerned the same tenant. Its cluster runs its own scheduler, the research project Amaenetes, which holds the `kube-scheduler` lease, meaning it declares itself the only active scheduler in the cluster, and does not place DaemonSet pods on nodes that are not Ready yet. The standard scheduler in the tenant's control plane waited for the lease, so Cilium pods never started on the new node, the node never became Ready, and MachineHealthCheck replaced it again and again. For the duration of the rollout we scaled Amaenetes down to zero replicas. The standard scheduler took the lease and placed the Cilium pods on the new nodes, the rollout finished, and then we gave Amaenetes back its two replicas. So before an upgrade, find out whether your tenant clusters run third-party schedulers, and decide whether to stop them for the rollout.

## When something goes wrong

An upgrade can get stuck at two stages: the migrations and the upgrade of a single HelmRelease. Below is how to investigate each case and whether you can roll back to the previous release.

If the migration Job fails, the platform's Helm release is not upgraded, and the other packages stay on their old charts, because the same release creates the new package descriptions. The Job retries up to three times, Flux retries the platform release every 30 seconds, and every new attempt continues from the first migration that has not run. The Job log shows the cause, and once it is fixed, the upgrade continues on its own.

If a single HelmRelease gets stuck, `kubectl get hr -A | grep -v True` and `kubectl describe hr` show its state. The operator limits each release's install and upgrade to ten minutes, after which Flux records the error and tries again. You can pause a single release with `flux suspend hr` or with the `spec.suspend` field: the operator preserves this field when it reconciles, so the release stays paused until you resume it.

You cannot roll back to the previous release with `helm rollback`: migrations and component upgrades change data irreversibly, as with Keycloak, LINSTOR, and Cluster API. The management cluster can be returned to its previous state only from the etcd snapshot taken before the upgrade; for tenant applications, it is their own backups.

## After the upgrade: a second check and a comparison of results

After the upgrade we ran the health check script again without changing the list of known failures. In the first run, two sections failed: KubeVirt and etcd. The KubeVirt section showed a `tenant-tainted` machine that MachineHealthCheck was deleting, a consequence of the scheduler problem described above. The etcd section reported leader changes in the last hour, although no leader had changed. Release 1.8 adds the labels of the owning application to pod metrics, so after the upgrade the monitoring system started recording these metrics as new series, and the old series ended. The check counts leader changes with `increase()` over the last hour, and it took the growth of the new series from zero for leader changes. The 1.8 upgrade guide warns about this: graphs show a break at the upgrade, and alert timers on those series start over. Checks that compare metrics over a period need to be read with this in mind right after an upgrade; an hour later the old series left the check's one-hour window, and the etcd section passed.

{{< figure src="healthcheck-after.gif" alt="Terminal: the health check right after the upgrade, with failures in the etcd and KubeVirt sections" width="720" >}}

The platform itself finished the upgrade at 04:12. Only the rollout of the `tenant-tainted` pool took longer: because of the Amaenetes scheduler, its new machines kept being replaced until we stopped that scheduler at 09:11, and the rollout finished a few minutes later. We ran the last check at 09:33 UTC, and, as before the upgrade, it found no new failures in any of the 17 sections.

The second question after an upgrade is what it restarted. We compared the pod lists from before and after, leaving out the stopped tenants, and counted a pod as kept if the list still had a pod with the same name and the same start time. Of 449 pods, 241 were kept and 208 were replaced. Most replacements were in `tenant-root` (44), where monitoring and SeaweedFS restarted, in LINSTOR (28), and in Kube-OVN (28). All 15 KubeVirt pods and the control plane pods of the management cluster were among those kept.

None of the six standalone tenant virtual machines rebooted: each kept its VirtualMachineInstance object with the same creation time, including the jump host of the environment, which has been running since August. The worker machines of tenant Kubernetes clusters, on the other hand, were replaced, because that is how the 1.8 upgrade works, and their pods moved to the new nodes.

After the upgrade, the Kubernetes cluster of `tenant-sankofa` was left with a Node object from a machine that MachineHealthCheck had deleted during the rollout. The machine itself was gone, so we deleted the object by hand. The stopped demo tenants remain off for now. When they are needed, the second script will start them from the saved state, Flux will upgrade their HelmReleases to the 1.8 charts, and the password move Job will need to run again to move the passwords of their databases.

## What the administrator did and what the platform did

We logged every command that changed anything in the cluster. Starting the upgrade itself took three commands. Before the upgrade we deleted the tenant of a finished project, grew the monitoring volumes, took a Velero backup, and stopped tenants. During and after the upgrade we needed seven commands: the memory limit of the Cluster API provider for KubeVirt, two quota changes for `tenant-tainted`, stopping and restarting that tenant's custom scheduler, re-pinning the feedback service, and deleting the leftover Node object.

The platform did the rest without the administrator. It upgraded 103 HelmReleases of platform components and 98 HelmReleases of tenant applications, respecting the 705 dependencies between them, ran four migrations, including the move of Strimzi objects to the new API version and of PostgreSQL passwords to the new store, carried out the rollout of the worker pools, and retried on its own whenever a release did not upgrade on the first attempt. The upgrade order is written down in the package descriptions, and migrations are numbered and run once each. What remains for the administrator is what the platform cannot know: memory and quota headroom, manual edits, data on local disks, and the decision about what may be restarted.

## A second example: a single-node cluster

On December 9 we upgraded Rivendell the same way. Rivendell is a Cozystack cluster on a single Talos virtual machine that serves a public website. The example shows how the same mechanism behaves on the smallest possible cluster. There, `helm upgrade` finished in 16 seconds, migrations 61 through 64 were done 1 minute 53 seconds after the command started, and all 121 HelmReleases were Ready after 16 minutes. Rivendell has no tenant Kubernetes clusters whose pools need a rollout. It did need one preparation step the workshop cluster did not: a single node has nowhere to spread replicas, so before the upgrade we set `scheduling.globalAppTopologySpreadConstraints` with `whenUnsatisfiable: ScheduleAnyway` in the platform Package. The website was checked once a minute and failed two checks in a row, at 21:15 and 21:16 UTC; during the same minutes the platform dashboard and the cluster's API server did not respond either.

## Upgrade order

This list follows the order we went through:

- [ ] Read the "Upgrading from …" guide for every minor release between the current and the target version, and turn each requirement into a check command.
- [ ] Find out the platform variant: on `default`, migrations are run by hand.
- [ ] Run the health check, look into every failure, fix new ones, and add old ones to the known failures file with a reason; save the output.
- [ ] Free up nearly full volumes that the upgrade will restart.
- [ ] Work out node memory and tenant quotas with room for one extra machine in every worker pool.
- [ ] Find replicas with local volumes that share a node.
- [ ] Record manual edits to objects the platform manages.
- [ ] Check third-party schedulers in tenant clusters.
- [ ] Take an etcd snapshot of the management cluster, a Velero backup, and an export of Cozystack objects.
- [ ] Stop the tenants that must not start, keeping their data.
- [ ] Find data in `hostPath` and `emptyDir` volumes and pods pinned to a node by name in tenant clusters.
- [ ] Save the installer values, check the `cozystack-version` ConfigMap, set the `keep` annotations, and run `helm upgrade` on the installer without `--reuse-values`.
- [ ] Right after that, raise the memory limit of the Cluster API provider for KubeVirt until the chart is fixed.
- [ ] Watch the operator log, the migration hook, the number of Ready HelmReleases, the worker pool rollouts, and the addresses that must stay up.
- [ ] Rerun the health check, allowing for the new metric series, compare it with the check before the upgrade and the pod lists from before and after, reapply manual edits that the upgrade reset to chart values, and delete Node objects without machines.
- [ ] After starting the stopped tenants, run the PostgreSQL password move Job again for the databases it skipped.

## The health check script

The script below, also available as a file, [cozystack-healthcheck.sh](cozystack-healthcheck.sh), was tested on a cluster running Cozystack 1.8.0. It is not tied to a version: it discovers component names and resource groups itself and skips sections for components the cluster does not have. It needs `kubectl` and `jq`, and takes the management cluster context from the `KUBE_CONTEXT` variable. Its first argument is the known failures file: one regular expression per line, each matched against the ID of a finding, the first field of its line; the comment at the top of the script lists the ID formats. The script only reads cluster state and exits with the number of sections that failed, and if any query to the cluster fails, the script counts the section as failed, whatever the known failures file allows.

```bash
KUBE_CONTEXT=admin@my-cluster ./cozystack-healthcheck.sh healthcheck.allow | tee healthcheck-before.txt
```

<details>
<summary>Full text of cozystack-healthcheck.sh</summary>

```bash
#!/bin/bash
# Cozystack cluster health check, run identically before and after an upgrade.
# Read-only: it only runs get/list, GET requests through the API server and "linstor ... list".
#
# Usage: KUBE_CONTEXT=<context> [KUBECONFIG=<file[:file]>] cozystack-healthcheck.sh [allowlist-file]
# Optional environment: HR_SAMPLE_GAP (seconds over which a HelmRelease must stay Reconciling, default 40),
# RESTART_GAP (seconds between the two restart-counter samples, default 180),
# REQUEST_TIMEOUT (kubectl request timeout, default 60s).
#
# Every section prints "== <name>", the evidence, and one of
#   RESULT <name>: OK (allowed pre-existing: N)
#   RESULT <name>: FAIL (N)
#   RESULT <name>: SKIPPED (not installed)
# and the run ends with "SUMMARY: N section(s) failed" (the exit code is N).
#
# Each finding is one line "<identifier> <details>". Identifier formats:
#   <namespace>/<name>             namespaced objects (pods, HelmReleases, VMs, machines, tenant APIs, ...)
#   <node name>                    nodes
#   pvc/<namespace>/<name>         PersistentVolumeClaims
#   alert/<namespace>/<alertname>  firing critical alerts
#   linstor-node/<node>            LINSTOR satellites that are not online
#   linstor-res/<resource>@<node>  LINSTOR resources that are degraded or disconnected
#   linstor/<what>                 LINSTOR controller problems
#   mgmt-etcd/<what>               management etcd
#   kubevirt/<name>                KubeVirt installation
#   apiserver/<what>               management API server
#   <section>/query-failed         a query failed; the section can not be trusted and never passes
# The allowlist holds known pre-existing failures: one extended regex per line, "#" starts a comment.
# A regex is matched against the identifier only (the first field), so anchor it: ^tenant-foo/bar$.
# shellcheck disable=SC2016 # jq programs use $variables of their own
set -u -o pipefail
export LC_ALL=C

CTX="${KUBE_CONTEXT:?set KUBE_CONTEXT to the management cluster context}"
HR_SAMPLE_GAP="${HR_SAMPLE_GAP:-40}"
RESTART_GAP="${RESTART_GAP:-180}"
REQUEST_TIMEOUT="${REQUEST_TIMEOUT:-60s}"
ALLOW="${1:-healthcheck.allow}"
# kubectl reads KUBECONFIG (including a:b lists) from the environment by itself.
k() { kubectl --context "$CTX" --request-timeout="$REQUEST_TIMEOUT" "$@"; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
FAILS=0 SEC="" SKIPPED=""
P="$TMP/problems"

# ---- helpers -------------------------------------------------------------------------------------
section() { SEC=$1; SKIPPED=""; : > "$P"; echo "== $2"; }
problem() { echo "$*" >> "$P"; }
skip() { echo "skipped: $*"; }
# get <out> <what> <kubectl args...>: fetch into <out>; on failure keep the reason in <out>.err.
get() {
  local out=$1 what=$2; shift 2
  rm -f "$out.err"
  if ! k "$@" > "$out" 2> "$TMP/stderr"; then
    echo "$what: $(grep -v '^$' "$TMP/stderr" | tail -n1 | cut -c1-200)" > "$out.err"; : > "$out"; return 1
  fi
}
# use <file>: succeed if the fetch behind <file> worked, otherwise record a query failure.
use() { if [ -e "$1.err" ]; then problem "$SEC/query-failed $(cat "$1.err")"; return 1; fi; }
# q <out> <what> <kubectl args...>: fetch inside a section.
q() { get "$@"; use "$1"; }
# j <jq args...>: jq that records a query failure when the input can not be parsed.
j() { jq "$@" || problem "$SEC/query-failed parse error in jq output"; }
# has <resource.group>: is this kind served by the cluster? Unknown when discovery failed completely.
has() { [ ! -s "$TMP/api-resources" ] || grep -qxF "$1" "$TMP/api-resources"; }
# first of several alternative kinds that exists, e.g. an API group renamed between releases
first_kind() { local r; for r in "$@"; do if [ -s "$TMP/api-resources" ] && grep -qxF "$r" "$TMP/api-resources"; then echo "$r"; return 0; fi; done; [ -s "$TMP/api-resources" ] || echo "$1"; }

result() {
  local name=$SEC
  awk 'NF && !seen[$0]++' "$P" > "$TMP/lines"
  if [ ! -s "$TMP/lines" ] && [ -n "$SKIPPED" ]; then echo "RESULT $name: SKIPPED (not installed)"; echo; return; fi
  : > "$TMP/hits"
  if [ -s "$TMP/allow.re" ] && [ -s "$TMP/lines" ]; then
    awk '{print $1}' "$TMP/lines" | grep -nEf "$TMP/allow.re" | cut -d: -f1 > "$TMP/hits"
  fi
  awk -v counts="$TMP/counts" -v hits="$TMP/hits" 'FILENAME==hits {hit[$1]=1; next}
    { if ((FNR in hit) && $1 !~ /\/query-failed$/) {print "  ALLOWED " $0; a++} else {print "  FAIL    " $0; b++} }
    END { print a+0, b+0 > counts }' "$TMP/hits" "$TMP/lines"
  local ok bad; read -r ok bad < "$TMP/counts"
  if [ "$bad" -eq 0 ]; then echo "RESULT $name: OK (allowed pre-existing: $ok)"
  else echo "RESULT $name: FAIL ($bad)"; FAILS=$((FAILS+1)); fi
  echo
}

ready_false='([.status.conditions[]?|select(.type=="Ready" and .status=="True")]|length)==0'
ready_msg='((.status.conditions[]?|select(.type=="Ready")|.message) // "no status")'

# ---- setup ---------------------------------------------------------------------------------------
date -u +"Health check at %Y-%m-%dT%H:%M:%SZ"; echo

: > "$TMP/allow.re"
if [ -f "$ALLOW" ]; then
  grep -vE '^[[:space:]]*(#|$)' "$ALLOW" > "$TMP/allow.re"
  grep -Ef "$TMP/allow.re" < /dev/null > /dev/null; [ $? -eq 2 ] && { echo "invalid regex in $ALLOW" >&2; exit 2; }
  echo "allowlist: $ALLOW ($(wc -l < "$TMP/allow.re" | tr -d ' ') patterns)"
else echo "allowlist: $ALLOW not found, no failure is allowed"; fi

# API discovery once: decides which optional components are installed.
DISCOVERY_RC=0
k api-resources -o name > "$TMP/api-resources" 2> "$TMP/discovery.err" || DISCOVERY_RC=$?
if [ ! -s "$TMP/api-resources" ]; then echo "API discovery failed: $(head -c 200 "$TMP/discovery.err")"
elif [ "$DISCOVERY_RC" -ne 0 ]; then echo "API discovery incomplete: $(head -c 200 "$TMP/discovery.err")"; fi
echo

HR=helmreleases.helm.toolkit.fluxcd.io
get "$TMP/pods.json" "pods" get -A pods -o json
get "$TMP/deploy.json" "deployments" get -A deploy -o json
has "$HR" && get "$TMP/hr.json" "helmreleases" get -A "$HR" -o json

# VictoriaMetrics: find a vmselect Service, preferring tenant-root, then any namespace.
VM_NS="" VM_SVC="" VM_PORT=""
if get "$TMP/vmsel.json" "vmselect services" get -A svc -l app.kubernetes.io/name=vmselect -o json; then
  read -r VM_NS VM_SVC VM_PORT < <(jq -r '[.items[] | {ns:.metadata.namespace, n:.metadata.name,
      p:(([.spec.ports[]|select(.name=="http")][0] // .spec.ports[0]).port)}]
    | sort_by((if .ns=="tenant-root" then 0 else 1 end), (if (.n|test("shortterm")) then 0 else 1 end))
    | .[0] // empty | "\(.ns) \(.n) \(.p)"' "$TMP/vmsel.json")
fi
# vmq <promql>: instant query through the API server service proxy, JSON on stdout.
vmq() { k get --raw "/api/v1/namespaces/$VM_NS/services/$VM_SVC:$VM_PORT/proxy/select/0/prometheus/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')"; }
# vm_rows <out> <promql> <jq value expression>: "<namespace>/<member> <value>" rows, sorted.
vm_rows() {
  local out=$1 query=$2 val=$3
  if ! vmq "$query" > "$out.json" 2> "$TMP/stderr"; then problem "$SEC/query-failed victoriametrics $query"; : > "$out"; return 1; fi
  j -r ".data.result[] | \"\((.metric.namespace // ((.metric.job // \"\") | split(\"/\")[0]) // \"\") | if . == \"\" then \"\" else . + \"/\" end)\(.metric.pod // .metric.instance // \"unknown\") \(.value[1] | tonumber? // null | if . == null or isnan then \"nan\" else $val end)\"" "$out.json" | sort > "$out"
}

# ---- nodes ---------------------------------------------------------------------------------------
section nodes "nodes (Ready, no pressure, versions)"
if q "$TMP/nodes.json" "nodes" get nodes -o json; then
  jq -r '"NAME KUBELET OS CORDONED", (.items[] | "\(.metadata.name) \(.status.nodeInfo.kubeletVersion) \(.status.nodeInfo.osImage|gsub(" ";"_")) \(.spec.unschedulable // false)")' "$TMP/nodes.json" | column -t
  j -r '.items[] | .metadata.name as $n | (.status.conditions[]? | select((.type=="Ready" and .status!="True") or (.type!="Ready" and .status=="True")) | "\($n) \(.type)=\(.status)"), (select(.spec.unschedulable==true) | "\($n) cordoned")' "$TMP/nodes.json" >> "$P"
fi
result

# ---- control plane -------------------------------------------------------------------------------
section control-plane "control plane (apiserver readyz, controller-manager, scheduler)"
if k get --raw='/readyz?verbose' > "$TMP/readyz" 2>&1; then grep -vE '^\[\+\]' "$TMP/readyz"; echo "apiserver readyz ok"
else cat "$TMP/readyz"; problem "apiserver/readyz failed"; fi
[ "$DISCOVERY_RC" -ne 0 ] && [ -s "$TMP/api-resources" ] && problem "apiserver/discovery incomplete: $(tr '\n' ' ' < "$TMP/discovery.err" | cut -c1-160)"
if use "$TMP/pods.json"; then
  jq -r '.items[] | select(.metadata.namespace=="kube-system" and (.metadata.name|test("^kube-(apiserver|controller-manager|scheduler)-"))) | "  \(.metadata.name) \(.status.phase) \(.spec.nodeName)"' "$TMP/pods.json"
  j -r '.items[] | select(.metadata.namespace=="kube-system" and (.metadata.name|test("^kube-(apiserver|controller-manager|scheduler)-"))) | select(([.status.containerStatuses[]?|select(.ready)]|length)==0) | "kube-system/\(.metadata.name) notready"' "$TMP/pods.json" >> "$P"
fi
result

# ---- etcd ----------------------------------------------------------------------------------------
section etcd "etcd (management etcd through the apiserver; tenant etcd clusters through their metrics)"
if k get --raw='/readyz/etcd' > /dev/null 2>&1; then echo "management etcd: apiserver /readyz/etcd ok"; else problem "mgmt-etcd/readyz failed"; fi
ETCD=$(first_kind etcdclusters.etcd-operator.cozystack.io etcdclusters.etcd.aenix.io)
if [ -n "$ETCD" ]; then
  if q "$TMP/etcd.json" "$ETCD" get -A "$ETCD" -o json; then
    jq -r '.items[] | "  etcdcluster \(.metadata.namespace)/\(.metadata.name) replicas=\(.spec.replicas // "-") readyMembers=\(.status.readyMembers // "-")"' "$TMP/etcd.json"
    # the older operator reports Ready, the newer one Available and Degraded: accept either
    j -r '.items[] | ([.status.conditions[]? | {(.type): .status}] | add // {}) as $c
      | select(($c.Ready // $c.Available // "False") != "True" or $c.Degraded == "True")
      | "\(.metadata.namespace)/\(.metadata.name) etcdcluster not healthy: Ready=\($c.Ready // "-") Available=\($c.Available // "-") Degraded=\($c.Degraded // "-")"' "$TMP/etcd.json" >> "$P"
  fi
else skip "etcd-operator EtcdCluster not installed"; fi
if [ -z "$VM_SVC" ]; then skip "no vmselect Service found, etcd metrics not checked"
else
  echo "metrics from $VM_NS/$VM_SVC:$VM_PORT"
  # the job label of the management API server differs between installations: discover it
  APIJOBS=""
  if vmq 'count by (job)(etcd_request_duration_seconds_bucket)' > "$TMP/jobs.json" 2> /dev/null; then
    APIJOBS=$(jq -r '[.data.result[].metric.job // empty | select(test("apiserver") and (contains("/")|not))] | join("|")' "$TMP/jobs.json")
  else problem "etcd/query-failed victoriametrics apiserver job discovery"; fi
  if [ -n "$APIJOBS" ]; then
    echo "management etcd, p99 apiserver->etcd request latency (5m, job=~\"$APIJOBS\"), seconds:"
    vm_rows "$TMP/lat" "histogram_quantile(0.99, sum by (instance,le)(rate(etcd_request_duration_seconds_bucket{job=~\"$APIJOBS\"}[5m])))" '. * 1000 | floor / 1000' && sed 's/^/  /' "$TMP/lat"
    awk '$2 != "nan" && $2 > 0.5 {print "mgmt-etcd/" $1 " p99 request latency " $2 "s"}' "$TMP/lat" >> "$P"
  else skip "no apiserver etcd_request_duration_seconds metrics in VictoriaMetrics"; fi
  echo "tenant etcd members: has_leader, leader changes 1h, p99 WAL fsync and backend commit (5m, ms), db MB / quota MB:"
  vm_rows "$TMP/e1" 'etcd_server_has_leader' '.'
  vm_rows "$TMP/e2" 'increase(etcd_server_leader_changes_seen_total[1h])' 'floor'
  vm_rows "$TMP/e3" 'histogram_quantile(0.99, sum by (job,namespace,pod,instance,le)(rate(etcd_disk_wal_fsync_duration_seconds_bucket[5m])))*1000' '. * 10 | floor / 10'
  vm_rows "$TMP/e4" 'histogram_quantile(0.99, sum by (job,namespace,pod,instance,le)(rate(etcd_disk_backend_commit_duration_seconds_bucket[5m])))*1000' '. * 10 | floor / 10'
  vm_rows "$TMP/e5" 'etcd_mvcc_db_total_size_in_bytes/1e6' 'floor'
  vm_rows "$TMP/e6" 'etcd_server_quota_backend_bytes/1e6' 'floor'
  # full outer join: a member that lacks one of the metrics is shown with "-" and reported
  awk -v problems="$P" '
    { f = FILENAME; sub(/.*\/e/, "", f); v[$1, f] = $2; if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 } }
    END {
      print "member leader changes1h fsync_p99_ms commit_p99_ms db_MB quota_MB"
      for (i = 1; i <= n; i++) {
        m = order[i]; line = m; miss = ""
        for (c = 1; c <= 6; c++) { x = ((m, c) in v) ? v[m, c] : "-"; val[c] = x; line = line " " x; if (x == "-") miss = miss " m" c }
        print line
        if (miss != "") print m " missing metrics:" miss > problems
        bad = (val[1] != "-" && val[1] != 1) || (val[2] ~ /^[0-9.]+$/ && val[2] > 2) || (val[3] ~ /^[0-9.]+$/ && val[3] > 100) \
           || (val[4] ~ /^[0-9.]+$/ && val[4] > 250) || (val[5] ~ /^[0-9.]+$/ && val[6] ~ /^[0-9.]+$/ && val[5] > 0.8 * val[6])
        if (bad) print m " leader=" val[1] " changes=" val[2] " fsync=" val[3] "ms commit=" val[4] "ms db=" val[5] "MB" > problems
      }
    }' "$TMP/e1" "$TMP/e2" "$TMP/e3" "$TMP/e4" "$TMP/e5" "$TMP/e6" | sort -k1,1 | column -t | sed 's/^/  /'
  echo "  (m1..m6 in a 'missing metrics' finding refer to the six columns after the member name)"
fi
result

# ---- packages ------------------------------------------------------------------------------------
section packages "Packages (all Ready)"
if ! has packages.cozystack.io; then SKIPPED=1; skip "packages.cozystack.io not installed"
elif q "$TMP/pkg.json" "packages" get packages.cozystack.io -o json; then
  echo "Packages: $(jq '.items|length' "$TMP/pkg.json")"
  j -r ".items[] | select($ready_false) | \"\(.metadata.name) \($ready_msg)\"" "$TMP/pkg.json" >> "$P"
fi
result

# ---- HelmReleases --------------------------------------------------------------------------------
section helmreleases "HelmReleases (Ready, not suspended, not reconciling)"
if ! has "$HR"; then SKIPPED=1; skip "$HR not installed"
elif use "$TMP/hr.json"; then
  echo "HelmReleases: $(jq '.items|length' "$TMP/hr.json")"
  j -r ".items[] | \"\(.metadata.namespace)/\(.metadata.name)\" as \$id
    | ( select(.spec.suspend==true) | \"\(\$id) suspended\" ),
      ( select($ready_false) | \"\(\$id) notready: \(${ready_msg}[0:160])\" )" "$TMP/hr.json" > "$TMP/hrf"
  # a release counts as rolling out only if it is Reconciling in three samples over HR_SAMPLE_GAP seconds
  reconciling='.items[] | select(.status.conditions[]?|select(.type=="Reconciling" and .status=="True")) | "\(.metadata.namespace)/\(.metadata.name)"'
  j -r "$reconciling" "$TMP/hr.json" | sort -u > "$TMP/rc1"
  for i in 2 3; do
    sleep $((HR_SAMPLE_GAP / 2))
    : > "$TMP/rc$i"
    if q "$TMP/hr$i.json" "helmreleases sample $i" get -A "$HR" -o json; then j -r "$reconciling" "$TMP/hr$i.json" | sort -u > "$TMP/rc$i"; fi
  done
  comm -12 "$TMP/rc1" "$TMP/rc2" | comm -12 - "$TMP/rc3" | sed "s/\$/ reconciling (in 3 samples over $HR_SAMPLE_GAP s)/" >> "$TMP/hrf"
  sort -u "$TMP/hrf" >> "$P"
fi
result

# ---- Flux sources --------------------------------------------------------------------------------
section flux-sources "Flux controllers and sources"
use "$TMP/deploy.json" && jq -r '.items[] | select(.metadata.name|test("^(flux|source-controller|helm-controller|kustomize-controller|notification-controller)")) | "  \(.metadata.namespace)/\(.metadata.name) \(.status.readyReplicas // 0)/\(.spec.replicas // 1)"' "$TMP/deploy.json"
found=0
for r in helmrepositories.source.toolkit.fluxcd.io ocirepositories.source.toolkit.fluxcd.io gitrepositories.source.toolkit.fluxcd.io helmcharts.source.toolkit.fluxcd.io externalartifacts.source.toolkit.fluxcd.io kustomizations.kustomize.toolkit.fluxcd.io; do
  has "$r" || continue
  found=1
  if q "$TMP/src.json" "$r" get -A "$r" -o json; then
    echo "${r%%.*}: $(jq '.items|length' "$TMP/src.json")"
    j -r --arg r "${r%%.*}" ".items[] | select($ready_false) | \"\(.metadata.namespace)/\(.metadata.name) \(\$r) notready: \(${ready_msg}[0:140])\"" "$TMP/src.json" >> "$P"
  fi
done
[ "$found" -eq 0 ] && { SKIPPED=1; skip "Flux source and kustomize APIs not installed"; }
result

# ---- pods ----------------------------------------------------------------------------------------
section pods "Pods (no CrashLoop/Error/Pending/ImagePull, all containers ready)"
if use "$TMP/pods.json"; then
  echo "Pods: $(jq '.items|length' "$TMP/pods.json")"
  j -r '.items[] | select(.status.phase!="Succeeded") | "\(.metadata.namespace)/\(.metadata.name)" as $id
    | ([.status.containerStatuses[]?, .status.initContainerStatuses[]? | .state.waiting.reason // empty] | map(select(.!="PodInitializing" and .!="ContainerCreating")) | unique) as $w
    | if .status.phase=="Pending" then "\($id) Pending \($w|join(","))"
      elif .status.phase=="Failed" then empty
      elif ($w|length)>0 then "\($id) \($w|join(","))"
      elif .status.phase=="Running" and ([.status.containerStatuses[]?|select(.ready|not)]|length)>0 and (.metadata.deletionTimestamp==null) then "\($id) notready"
      else empty end' "$TMP/pods.json" >> "$P"
fi
result
if [ ! -e "$TMP/pods.json.err" ]; then
  echo "(information) pods in phase Failed, left over from finished Jobs or evictions, not running anything:"
  jq -r '.items[] | select(.status.phase=="Failed") | "  \(.metadata.namespace)/\(.metadata.name) owner=\(.metadata.ownerReferences[0].kind // "none") \(.status.reason // "")"' "$TMP/pods.json"
  echo
fi

# ---- restarts ------------------------------------------------------------------------------------
section restarts "Restart counters (pods whose restarts grew between two samples ${RESTART_GAP}s apart)"
restarts='.items[] | "\(.metadata.namespace)/\(.metadata.name) \([.status.containerStatuses[]?.restartCount]|add // 0)"'
if use "$TMP/pods.json"; then
  j -r "$restarts" "$TMP/pods.json" | sort > "$TMP/r1"
  sleep "$RESTART_GAP"
  if q "$TMP/pods2.json" "pods second sample" get -A pods -o json; then
    j -r "$restarts" "$TMP/pods2.json" | sort > "$TMP/r2"
    join "$TMP/r1" "$TMP/r2" | awk '$3>$2 {print $1" restarts "$2"->"$3}' >> "$P"
  fi
fi
result

# ---- workloads -----------------------------------------------------------------------------------
section workloads "Workloads at desired replicas (Deployments, StatefulSets, DaemonSets)"
use "$TMP/deploy.json" && j -r '.items[] | select((.spec.replicas//1)>0 and ((.status.availableReplicas//0)<(.spec.replicas//1) or (.status.updatedReplicas//0)<(.spec.replicas//1))) | "\(.metadata.namespace)/\(.metadata.name) deploy \(.status.availableReplicas//0)/\(.spec.replicas//1)"' "$TMP/deploy.json" >> "$P"
q "$TMP/sts.json" "statefulsets" get -A sts -o json && j -r '.items[] | select((.spec.replicas//1)>0 and (.status.readyReplicas//0)<(.spec.replicas//1)) | "\(.metadata.namespace)/\(.metadata.name) sts \(.status.readyReplicas//0)/\(.spec.replicas//1)"' "$TMP/sts.json" >> "$P"
q "$TMP/ds.json" "daemonsets" get -A ds -o json && j -r '.items[] | select((.status.numberReady//0)<(.status.desiredNumberScheduled//0) or (.status.updatedNumberScheduled//0)<(.status.desiredNumberScheduled//0)) | "\(.metadata.namespace)/\(.metadata.name) ds \(.status.numberReady//0)/\(.status.desiredNumberScheduled//0)"' "$TMP/ds.json" >> "$P"
result

# ---- networking ----------------------------------------------------------------------------------
section networking "Networking: Cilium, Kube-OVN, MetalLB, ingress"
# network components are recognised by their app label, in whatever namespace the variant puts them
netapp='(.metadata.labels["app.kubernetes.io/name"] // .metadata.labels.app // .metadata.labels["k8s-app"] // "") | test("^(cilium|kube-ovn|ovn-|ovs|metallb|speaker|ingress-nginx)")'
[ -e "$TMP/ds.json.err" ] || jq -r ".items[] | select(.spec.template | $netapp) | \"  ds \(.metadata.namespace)/\(.metadata.name) desired=\(.status.desiredNumberScheduled//0) ready=\(.status.numberReady//0)\"" "$TMP/ds.json"
use "$TMP/deploy.json" && jq -r ".items[] | select(.spec.template | $netapp) | \"  deploy \(.metadata.namespace)/\(.metadata.name) \(.status.readyReplicas//0)/\(.spec.replicas//1)\"" "$TMP/deploy.json"
use "$TMP/pods.json" && j -r ".items[] | select($netapp) | select(.status.phase!=\"Running\" and .status.phase!=\"Succeeded\") | \"\(.metadata.namespace)/\(.metadata.name) \(.status.phase)\"" "$TMP/pods.json" >> "$P"
result

# ---- storage -------------------------------------------------------------------------------------
section storage "Storage: LINSTOR nodes, storage pools, resources (no degraded/outdated/disconnected), PVC resizes"
if has linstorclusters.piraeus.io || has linstorsatellites.piraeus.io; then
  LP=""
  use "$TMP/pods.json" && read -r LNS LP LC < <(jq -r '[.items[] | select(.metadata.labels["app.kubernetes.io/component"]=="linstor-controller" and .status.phase=="Running")][0] // empty
    | "\(.metadata.namespace) \(.metadata.name) \(([.spec.containers[].name|select(test("linstor-controller"))][0]) // .spec.containers[0].name)"' "$TMP/pods.json")
  if [ -n "$LP" ]; then
    echo "controller: $LNS/$LP"
    L() { k -n "$LNS" exec "$LP" -c "$LC" -- linstor -m --no-color "$@"; }
    if L node list > "$TMP/ln.json" 2> "$TMP/stderr" && jq -e . "$TMP/ln.json" > /dev/null 2>&1; then
      jq -r '"NODE TYPE STATE", (.[0][] | "\(.name) \(.type) \(.connection_status)")' "$TMP/ln.json" | column -t | sed 's/^/  /'
      j -r '.[0][] | select(.connection_status!="ONLINE") | "linstor-node/\(.name) \(.connection_status)"' "$TMP/ln.json" >> "$P"
    else problem "storage/query-failed linstor node list"; fi
    if L resource list > "$TMP/lr.json" 2> "$TMP/stderr" && jq -e . "$TMP/lr.json" > /dev/null 2>&1; then
      echo "LINSTOR resources: $(jq '.[0]|length' "$TMP/lr.json")"
      # a DRBD replica is faulty when a volume is not UpToDate/Diskless or a peer connection is down
      j -r '.[0][] | select(.layer_object.type=="DRBD") | "linstor-res/\(.name)@\(.node_name)" as $id
        | ([.volumes[]? | .state.disk_state // "unknown" | select(.!="UpToDate" and .!="Diskless" and .!="TieBreaker")] | unique) as $d
        | ([.layer_object.drbd.connections // {} | to_entries[] | select(.value.connected!=true) | "\(.key):\(.value.message)"]) as $c
        | select(($d|length)>0 or ($c|length)>0) | "\($id) disk=\($d|join(",")) conns=\($c|join(","))"' "$TMP/lr.json" > "$TMP/lf"
      echo "faulty resources: $(wc -l < "$TMP/lf" | tr -d ' ')"; sed 's/^/  /' "$TMP/lf"; cat "$TMP/lf" >> "$P"
    else problem "storage/query-failed linstor resource list"; fi
    if L storage-pool list > "$TMP/sp.json" 2> "$TMP/stderr" && jq -e . "$TMP/sp.json" > /dev/null 2>&1; then
      jq -r '"POOL NODE DRIVER FREE_GiB TOTAL_GiB", (.[0][] | select(.provider_kind!="DISKLESS") | "\(.storage_pool_name) \(.node_name) \(.provider_kind) \((.free_capacity//0)/1048576|floor) \((.total_capacity//0)/1048576|floor)")' "$TMP/sp.json" | column -t | sed 's/^/  /'
      j -r '.[0][] | select((.reports // []) | map(select(.ret_code < 0)) | length > 0) | "linstor-pool/\(.storage_pool_name)@\(.node_name) has error reports"' "$TMP/sp.json" >> "$P"
    else problem "storage/query-failed linstor storage-pool list"; fi
    if L error-reports list --since 1d > "$TMP/er.json" 2> /dev/null; then echo "LINSTOR error reports in the last day: $(jq 'length' "$TMP/er.json" 2> /dev/null || echo '?')"; fi
  else problem "linstor/controller no running linstor-controller pod"; fi
else skip "LINSTOR (piraeus.io) not installed"; fi
q "$TMP/pvc.json" "pvcs" get -A pvc -o json && j -r '.items[] | select(.status.phase!="Bound" or ((.status.conditions//[])|map(.type)|any(test("Resiz")))) | "pvc/\(.metadata.namespace)/\(.metadata.name) \(.status.phase) \([.status.conditions[]?.type]|join(","))"' "$TMP/pvc.json" >> "$P"
result

# ---- KubeVirt ------------------------------------------------------------------------------------
section kubevirt "KubeVirt: components, VMs, VMIs, live migrations"
if ! has virtualmachines.kubevirt.io; then SKIPPED=1; skip "KubeVirt not installed"
else
  if q "$TMP/kv.json" "kubevirt" get -A kubevirts.kubevirt.io -o json; then
    jq -r '.items[] | "  kubevirt \(.metadata.namespace)/\(.metadata.name) \(.status.phase)"' "$TMP/kv.json"
    j -r '.items[] | select(.status.phase!="Deployed") | "kubevirt/\(.metadata.name) \(.status.phase)"' "$TMP/kv.json" >> "$P"
  fi
  if q "$TMP/vm.json" "virtualmachines" get -A virtualmachines.kubevirt.io -o json; then
    jq -r '[.items[] | .status.printableStatus // "Unknown"] | group_by(.) | .[] | "  VM status: \(length) \(.[0])"' "$TMP/vm.json"
    # only VMs that should run are checked; Halted, Manual and Once leave the power state to the user
    j -r '.items[] | (.spec.runStrategy // (if .spec.running then "Always" else "Halted" end)) as $s
      | select(($s=="Always" or $s=="RerunOnFailure") and .status.printableStatus!="Running")
      | "\(.metadata.namespace)/\(.metadata.name) vm \(.status.printableStatus // "Unknown") (runStrategy \($s))"' "$TMP/vm.json" >> "$P"
  fi
  q "$TMP/vmi.json" "virtualmachineinstances" get -A virtualmachineinstances.kubevirt.io -o json && echo "VMIs: $(jq '.items|length' "$TMP/vmi.json")"
  q "$TMP/vmim.json" "migrations" get -A virtualmachineinstancemigrations.kubevirt.io -o json && j -r '.items[] | select(.status.phase!="Succeeded" and .status.phase!="Failed") | "\(.metadata.namespace)/\(.metadata.name) vmim \(.status.phase)"' "$TMP/vmim.json" >> "$P"
fi
result

# ---- tenant clusters -----------------------------------------------------------------------------
section tenant-clusters "Tenant Kubernetes clusters (Kamaji control planes, CAPI machines, apps)"
TCP=tenantcontrolplanes.kamaji.clastix.io found=0
if has "$TCP"; then found=1
  if q "$TMP/tcp.json" "tenantcontrolplanes" get -A "$TCP" -o json; then
    jq -r '"NAMESPACE NAME VERSION STATUS", (.items[] | "\(.metadata.namespace) \(.metadata.name) \(.spec.kubernetes.version) \(.status.kubernetesResources.version.status // "-")")' "$TMP/tcp.json" | column -t
    j -r '.items[] | select(.status.kubernetesResources.version.status!="Ready") | "\(.metadata.namespace)/\(.metadata.name) tcp \(.status.kubernetesResources.version.status // "no status")"' "$TMP/tcp.json" >> "$P"
  fi
else skip "Kamaji not installed"; fi
if has machines.cluster.x-k8s.io; then found=1
  if q "$TMP/md.json" "machinedeployments" get -A machinedeployments.cluster.x-k8s.io -o json; then
    jq -r '"NAMESPACE MACHINEDEPLOYMENT DESIRED READY PHASE", (.items[] | "\(.metadata.namespace) \(.metadata.name) \(.spec.replicas // 0) \(.status.readyReplicas // 0) \(.status.phase // "-")")' "$TMP/md.json" | column -t
  fi
  q "$TMP/m.json" "machines" get -A machines.cluster.x-k8s.io -o json && j -r '.items[] | select(.status.phase!="Running" or .metadata.deletionTimestamp!=null) | "\(.metadata.namespace)/\(.metadata.name) machine \(.status.phase // "no status")\(if .metadata.deletionTimestamp then " deleting" else "" end)"' "$TMP/m.json" >> "$P"
else skip "Cluster API not installed"; fi
if has kuberneteses.apps.cozystack.io; then found=1
  q "$TMP/kapp.json" "kubernetes apps" get -A kuberneteses.apps.cozystack.io -o json && j -r ".items[] | select($ready_false) | \"\(.metadata.namespace)/\(.metadata.name) kubernetes-app notready\"" "$TMP/kapp.json" >> "$P"
fi
if has workloadmonitors.cozystack.io; then
  q "$TMP/wm.json" "workloadmonitors" get -A workloadmonitors.cozystack.io -o json && j -r '.items[] | select(.status.operational==false) | "\(.metadata.namespace)/\(.metadata.name) workloadmonitor not operational"' "$TMP/wm.json" >> "$P"
fi
[ "$found" -eq 0 ] && SKIPPED=1
result

# ---- tenant cluster APIs -------------------------------------------------------------------------
section tenant-cluster-apis "Tenant cluster APIs (readyz and node readiness through each admin kubeconfig)"
if ! has "$TCP"; then SKIPPED=1; skip "Kamaji not installed"
elif use "$TMP/tcp.json"; then
  tk() { kubectl --kubeconfig "$kcf" --request-timeout=15s "$@"; }
  while read -r ns name st secret; do
    [ -n "$ns" ] || continue
    id="$ns/$name"
    # A quick probe through the management API service proxy tells a control plane that is down
    # (no endpoints, e.g. a hibernated cluster) from one that is up, without waiting for timeouts.
    proxy=$(k --request-timeout=15s get --raw "/api/v1/namespaces/$ns/services/https:$name:6443/proxy/readyz" 2>&1 | head -1)
    case "$proxy" in *"(ServiceUnavailable)"*|*"(NotFound)"*)
      echo "$id status=$st readyz=${proxy:0:60}"; problem "$id api down: ${proxy:0:80}"; continue;; esac
    if ! k -n "$ns" get secret "$secret" -o json > "$TMP/secret.json" 2> "$TMP/stderr"; then
      if grep -q NotFound "$TMP/stderr"; then echo "$id status=$st admin kubeconfig secret $secret not found"; problem "$id kubeconfig secret $secret not found"
      else echo "$id status=$st admin kubeconfig secret $secret not readable"; problem "$SEC/query-failed secret $ns/$secret: $(head -c 120 "$TMP/stderr" | tr '\n' ' ')"; fi
      rm -f "$TMP/secret.json"; continue
    fi
    # the admin kubeconfig holds credentials: a private temporary file, removed right after use
    kcf=$(mktemp "$TMP/kubeconfig.XXXXXX"); chmod 600 "$kcf"
    jq -r '.data["super-admin.conf"] // .data["admin.conf"] // empty | @base64d' "$TMP/secret.json" > "$kcf" 2> /dev/null
    rm -f "$TMP/secret.json"
    if [ ! -s "$kcf" ]; then
      echo "$id status=$st secret $secret has no super-admin.conf or admin.conf"; problem "$id kubeconfig secret $secret has no kubeconfig"
    elif code=$(tk get --raw /readyz 2>&1 | head -1); [ "$code" != "ok" ]; then
      echo "$id status=$st readyz=${code:0:60} (through the management service proxy: ${proxy:0:40})"
      problem "$id api readyz=${code:0:80}"
    elif tk get nodes -o json > "$TMP/tnodes.json" 2> "$TMP/stderr"; then
      nodes=$(jq -r '"\([.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True"))]|length)/\(.items|length)"' "$TMP/tnodes.json")
      echo "$id status=$st readyz=ok readyNodes=$nodes"
      j -r --arg id "$id" '.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True")|not) | "\($id) node \(.metadata.name) notready"' "$TMP/tnodes.json" >> "$P"
      [ "${nodes#*/}" = "0" ] && problem "$id no nodes"
    else
      echo "$id status=$st readyz=ok readyNodes=?"; problem "$SEC/query-failed nodes of $id: $(head -c 120 "$TMP/stderr" | tr '\n' ' ')"
    fi
    rm -f "$kcf"
  done < <(jq -r '.items[] | "\(.metadata.namespace) \(.metadata.name) \(.status.kubernetesResources.version.status // "-") \(.status.kubeconfig.admin.secretName // "\(.metadata.name)-admin-kubeconfig")"' "$TMP/tcp.json")
fi
result

# ---- monitoring ----------------------------------------------------------------------------------
section monitoring "Monitoring: VictoriaMetrics, Grafana, Alerta, firing critical alerts"
if [ -e "$TMP/vmsel.json.err" ]; then use "$TMP/vmsel.json"
elif [ -z "$VM_SVC" ]; then SKIPPED=1; skip "no vmselect Service found (VictoriaMetrics not installed)"
else
  echo "vmselect: $VM_NS/$VM_SVC:$VM_PORT"
  for r in vmclusters.operator.victoriametrics.com vmalerts.operator.victoriametrics.com vmalertmanagers.operator.victoriametrics.com; do
    has "$r" && k -n "$VM_NS" get "$r" 2> /dev/null
  done
  use "$TMP/deploy.json" && jq -r --arg ns "$VM_NS" '.items[] | select(.metadata.namespace==$ns and (.metadata.name|test("grafana|alerta"))) | "  \(.metadata.name) \(.status.readyReplicas // 0)/\(.spec.replicas // 1)"' "$TMP/deploy.json"
  if vmq 'ALERTS{alertstate="firing",severity=~"critical"}' > "$TMP/al.json" 2> /dev/null; then
    j -r '.data.result[]? | "alert/\(.metric.namespace // "-")/\(.metric.alertname) \(.metric.pod // .metric.instance // "")"' "$TMP/al.json" | sort -u > "$TMP/alerts"
    sed 's/^/  /' "$TMP/alerts"; echo "firing critical alerts: $(wc -l < "$TMP/alerts" | tr -d ' ')"
    cat "$TMP/alerts" >> "$P"
  else problem "monitoring/query-failed victoriametrics ALERTS"; fi
fi
result

# ---- certificates --------------------------------------------------------------------------------
section certificates "cert-manager certificates (Ready, not expiring within 14 days)"
if ! has certificates.cert-manager.io; then SKIPPED=1; skip "cert-manager not installed"
elif q "$TMP/cert.json" "certificates" get -A certificates.cert-manager.io -o json; then
  echo "Certificates: $(jq '.items|length' "$TMP/cert.json")"
  lim=$(date -u -v+14d +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -d '+14 days' +%Y-%m-%dT%H:%M:%SZ)
  j -r --arg lim "$lim" ".items[] | \"\(.metadata.namespace)/\(.metadata.name)\" as \$id | (select($ready_false) | \"\(\$id) notready\"), (select((.status.notAfter//\"9999\") < \$lim) | \"\(\$id) expires \(.status.notAfter)\")" "$TMP/cert.json" >> "$P"
fi
result

# ---- backups -------------------------------------------------------------------------------------
section backups "Backups (Velero, backup classes, recent backup jobs)"
if ! has backupstoragelocations.velero.io; then SKIPPED=1; skip "Velero not installed"
else
  if q "$TMP/bsl.json" "backupstoragelocations" get -A backupstoragelocations.velero.io -o json; then
    jq -r '.items[] | "  bsl \(.metadata.namespace)/\(.metadata.name) \(.status.phase // "-")"' "$TMP/bsl.json"
    j -r '.items[] | select(.status.phase!="Available") | "\(.metadata.namespace)/\(.metadata.name) bsl \(.status.phase // "no status")"' "$TMP/bsl.json" >> "$P"
  fi
  has schedules.velero.io && k get schedules.velero.io -A 2> /dev/null | head
  has backups.velero.io && k get backups.velero.io -A --sort-by=.metadata.creationTimestamp 2> /dev/null | tail -5
fi
has backupclasses.backups.cozystack.io && k get backupclasses.backups.cozystack.io -A 2> /dev/null
has plans.backups.cozystack.io && k get plans.backups.cozystack.io -A 2> /dev/null | head
result

echo "== Jobs running now"
if get "$TMP/jobs.json" "jobs" get -A jobs -o json; then
  jq -r '.items[] | select((.status.active//0)>0) | "\(.metadata.namespace)/\(.metadata.name) active since \(.status.startTime)"' "$TMP/jobs.json"
else cat "$TMP/jobs.json.err"; fi
echo
echo "SUMMARY: $FAILS section(s) failed"
exit $FAILS
```

</details>

## Documentation

- [Upgrading Cozystack and Post-upgrade Checks](https://cozystack.io/docs/v1.8/operations/cluster/upgrade/): the general Cozystack upgrade procedure and the checks after it.
- [Upgrading from v1.7 to v1.8](https://cozystack.io/docs/v1.8/operations/cluster/upgrade-to-v1.8/): the 1.8 upgrade guide, with requirements, migrations 61 to 64, worker rollouts, and replica spreading.
- [Variants](https://cozystack.io/docs/v1.8/operations/configuration/variants/): platform variants, including `default`, where migrations are run by hand.
- [Platform Package](https://cozystack.io/docs/v1.8/operations/configuration/platform-package/): platform settings in the `cozystack.cozystack-platform` Package.
- [Cozystack v1.8.0 release](https://github.com/cozystack/cozystack/releases/tag/v1.8.0): the full list of changes and breaking changes.
- [cozystack#5439](https://github.com/cozystack/cozystack/issues/5439): the memory limit of the Cluster API provider for KubeVirt.
- [Flux: HelmRelease](https://fluxcd.io/flux/components/helm/helmreleases/): how Flux installs, upgrades, and retries Helm releases.
- [Helm: the resource-policy keep annotation](https://helm.sh/docs/howto/charts_tips_and_tricks/#tell-helm-not-to-uninstall-a-resource): how to stop Helm from deleting a resource.
- [Talos: Disaster Recovery](https://www.talos.dev/v1.12/advanced/disaster-recovery/): etcd snapshots and cluster recovery on Talos Linux.
- [Velero: Backup Reference](https://velero.io/docs/main/backup-reference/): Velero backup parameters.

## Join the community

- [Cozystack on GitHub](https://github.com/cozystack/cozystack)
- [Telegram group](https://t.me/cozystack)
- [Slack channel](https://kubernetes.slack.com/archives/C06L3CPRVN1) (get an invite at [slack.kubernetes.io](https://slack.kubernetes.io))
- [Community meeting calendar](https://calendar.google.com/calendar?cid=ZTQzZDIxZTVjOWI0NWE5NWYyOGM1ZDY0OWMyY2IxZTFmNDMzZTJlNjUzYjU2ZGJiZGE3NGNhMzA2ZjBkMGY2OEBncm91cC5jYWxlbmRhci5nb29nbGUuY29t)
