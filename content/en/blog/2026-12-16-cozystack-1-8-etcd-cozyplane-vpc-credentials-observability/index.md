---
title: "Cozystack 1.8: a dedicated etcd for every Kubernetes cluster, VPCs on cozyplane, passwords that aren't stored, logs and metrics in the console, and SBOMs"
slug: cozystack-1-8-etcd-cozyplane-vpc-credentials-observability
date: 2026-12-16
author: "Timur Tukaev"
description: "Cozystack 1.8.0 gives every tenant Kubernetes cluster its own etcd, adds the cozyplane network with VPCs, issues PostgreSQL passwords without storing them, brings logs and metrics into the console, and signs every release file and image."
images:
  - "cover.png"
article_types:
  - release
topics:
  - platform
  - kubernetes
  - networking
  - observability
  - security
---

{{< figure src="cover.png" alt="Cozystack 1.8 release banner" width="720" >}}

Cozystack 1.8.0 is out. It's a big release: between 1.7.0 and 1.8.0, about 290 pull requests from 33 people landed in the repository, and six of them made their first contribution to the project. The main changes in 1.8 are about how tenants are isolated from each other and how they can trust the platform.

Every tenant Kubernetes cluster now gets its own etcd instead of sharing one with the whole tenant. A new network plugin, cozyplane, brings real VPCs to both clusters and virtual machines. PostgreSQL passwords are no longer kept in secrets: a dedicated API issues and revokes them. Tenants see the logs and metrics of their applications right in the console and can query them with their own Kubernetes token. And every release file and image is signed, so you can verify the signatures yourself.

> **What is Cozystack**
>
> Cozystack is an open source platform for building a cloud on bare metal. It lets you deploy managed Kubernetes, Database as a Service, Applications as a Service and virtual machines based on KubeVirt. Inside the platform, you can run databases, object storage, message brokers, Kubernetes clusters and other services through a single API and management interface. Cozystack is a CNCF project and is distributed under the Apache 2.0 license.

## A dedicated etcd for every tenant Kubernetes cluster

Before 1.8, all Kubernetes clusters in a tenant stored their state in the tenant's shared etcd. That caused two problems. A heavy cluster that wrote a lot to etcd slowed down its neighbors in the same tenant, and a tenant had to turn on `etcd: true` before it could order Kubernetes at all.

Now every new cluster gets its own etcd. Along with the cluster, the platform creates an `EtcdCluster` object named `kubernetes-<name>-etcd` and a `DataStore` for Kamaji, which the cluster's control plane uses to connect to that etcd. The etcd is deleted together with the cluster. The `etcd.replicas` parameter sets the size of the etcd cluster: three members by default, or one for test environments. etcd resources count against the tenant's quota: each member gets 1000m CPU and 512Mi of memory in limits by default, plus a 4Gi volume. Existing clusters stay on the tenant's shared etcd; migration 63 only lists them and changes nothing.

In the recording, the shared etcd is turned off for the `blog18` tenant (`etcd: false`), and we order a cluster named `demo` with a single etcd member. The `EtcdCluster` appears 9 seconds after `kubectl apply`, and the `DataStore` follows at 15 seconds:

{{< figure src="tenant-k8s-own-etcd-1-create.gif" alt="Ordering a cluster with its own etcd" width="720" >}}

A little later, the cluster and its worker pool become Ready. The etcd member runs as the `kubernetes-demo-etcd-*` pod, the cluster's control plane uses the `tenant-blog18.kubernetes-demo` DataStore, and inside the tenant cluster a worker node on Talos v1.13.12 is Ready:

{{< figure src="tenant-k8s-own-etcd-2-ready.gif" alt="The cluster with its own etcd is ready" width="720" >}}

The cluster's Workloads tab in the console shows all three pieces: the control plane pod, the etcd pod, and the `virt-launcher` pod of the worker node's virtual machine.

{{< figure src="tenant-k8s-own-etcd-console-workloads.png" alt="The Workloads tab of the demo cluster in the console" width="720" >}}

## cozyplane networking and VPCs for clusters and virtual machines

Cozystack 1.8 adds a new networking variant, cozyplane. It's an eBPF-based CNI with its own aggregated API server, `sdn.cozystack.io`, and a socket-level kube-proxy replacement. In this variant, it replaces Kube-OVN, Cilium and kube-proxy at once.

The main thing cozyplane gives tenants is real VPCs. A new VirtualPrivateCloud application creates a VPC inside the tenant's namespace, with peering between VPCs and an optional gateway to the outside. You can put a virtual machine into a VPC, and it keeps its IP and MAC addresses across restarts and live migration. You can also put a whole tenant Kubernetes cluster there: its control plane, its etcd and the virtual machines of its worker nodes. The cluster has a new `network.name` field for that.

cozyplane is opt-in, and you choose it when you install a new cluster. It doesn't enforce `CiliumNetworkPolicy` policies, so keep that in mind when you pick a variant. On a running 1.8 cluster, the platform won't switch networking variants without an explicit `networking.acknowledgeVariantChange` confirmation, and we didn't do that on our test environment, which runs next to production. So the only thing we can show is the new VPC field in the cluster form:

{{< figure src="tenant-k8s-console-edit-form-vpc-field.png" alt="The network field in the Kubernetes cluster form" width="720" >}}

## PostgreSQL passwords are issued and revoked, not stored

PostgreSQL user passwords used to live in the `<release>-credentials` secret, so anyone who could read the namespace's secrets saw every password. 1.8 introduces the Credentials API, `credentials.core.cozystack.io`, with two actions: `mint` issues a new password and shows it once, and `revoke` revokes a password without issuing a new one. The password isn't stored anywhere in readable form.

In the recording, the `shop` database has two users, `web` and `report`. Both passwords are `NotIssued`, and the old `postgres-shop-credentials` secret is gone. We mint a password for `web` (it's masked in the recording), log in with it through `psql`, and see PostgreSQL 18.7 on Debian trixie. Then we revoke `report`, and the list shows `Minted` and `Revoked`:

{{< figure src="credentials-api-mint-revoke.gif" alt="Minting and revoking a password through the Credentials API" width="720" >}}

The console has the same thing on a new Credentials tab. It tells you up front that it doesn't store passwords and shows a new password only once:

{{< figure src="credentials-api-console-tab.png" alt="The Credentials tab of the shop database" width="720" >}}

During the upgrade, existing databases move to the Credentials API, and the `users.<name>.password` field is no longer used. Databases with `createRole: true` aren't migrated automatically; they get the `CredentialsMigrationIncomplete` condition instead. You'll need to switch the clients of those databases to the new password system.

## Logs and metrics in the console, scoped to the tenant

To see the logs of their database or a chart of its load, tenants used to need access to Grafana. In 1.8, logs and metrics are right in the console. Every application has new Logs and Metrics tabs, and every namespace has a shared logs page.

A database's Metrics tab shows CPU and memory charts for each pod over the last hour, 6 hours, day and week:

{{< figure src="observability-postgres-metrics-tab.png" alt="The Metrics tab of the shop database" width="720" >}}

The Logs tab shows CloudNativePG log lines with filters by pod, container and LogsQL query, and it can follow new lines as they arrive:

{{< figure src="observability-postgres-logs-tab.png" alt="The Logs tab of the shop database" width="720" >}}

The namespace logs page shows everything the tenant's applications write. In the screenshot, a tenant cluster is starting up, and the logs include entries about importing the worker node's disk, etcd and the autoscaler:

{{< figure src="observability-namespace-logs.png" alt="Logs of all the tenant's applications" width="720" >}}

Behind these pages is a new observability proxy. A tenant queries logs from VictoriaLogs and metrics from VictoriaMetrics at `/apis/cozystack.io/v1alpha1/namespaces/<ns>/{logs,metrics}/`, and at a per-application path in `apps.cozystack.io`. The proxy checks a regular Kubernetes token, and reading requires the `view` role in the tenant. That means the same access works from any client, not only the console. In the recording, we take a ten-minute token for the tenant's service account, read the database's logs, its sizes and the CPU of its pods with PromQL queries, and a request for the logs of `tenant-root` gets `forbidden (HTTP 403)`:

{{< figure src="observability-proxy-logs-metrics.gif" alt="Logs and metrics with your own token, and a denied request to another namespace" width="720" >}}

The proxy is on by default in the full platform variants and opt-in in the lightweight ones. For external clients, you can publish it as `observability-proxy.<host>`. Container metrics and logs now carry application labels, `apps_cozystack_io_application_{group,kind,name}`, so you can filter them by application instead of by pod name.

## Signed releases, SBOMs and image provenance

If you install the platform in a regulated environment or an air-gapped network, you need to prove that every file and image came from the project's release process and wasn't swapped along the way. Starting with 1.8, release files are signed. The checksum list `cozystack-checksums.txt` comes with a keyless Sigstore bundle, and the source code comes with an SBOM, `cozystack-source-sbom.spdx.json`. Every image the project builds is signed with cosign, and the release ships a list of images by digest, `cozystack-images.txt`, along with an image SBOM. Each image carries SPDX SBOM and SLSA provenance attestations.

In the recording, we download the 1.8.0 release files in a throwaway pod with cosign 3.1.3. `cosign verify-blob` confirms the signature of the checksum list (`Verified OK`), and `sha256sum` confirms each file. Then we take the digest of the operator running on our test environment, find the same digest among the 62 images in `cozystack-images.txt`, and check its signature with `cosign verify`. The last step shows that the source SBOM, in SPDX 2.3 format, describes 1293 packages:

{{< figure src="signed-release-cosign-verify.gif" alt="Verifying the signatures of the release and the operator image" width="720" >}}

The verification steps are described in `docs/release/signatures-and-sbom.md`. You'll need cosign 3.1.3 or later, or 2.6.5 or later.

## Blockstor, a new storage backend (experimental)

1.8 adds Blockstor, an experimental storage backend. It's a storage control plane compatible with the LINSTOR API, and you can choose it for a new cluster with `storage.backend: blockstor`. An existing cluster on LINSTOR can move to Blockstor through `storage.blockstorMigration`: first in `hold` mode, then `adopt`. LINSTOR remains the default.

## What else is new

### Kubernetes and virtual machines

- Backups for tenant Kubernetes clusters. The new `Kubernetes` strategy saves the etcd state, the control plane certificates and volume data. On restore, a deleted cluster comes back with its original CA, and a running one rolls back to the backup; you can restore etcd and volumes separately. If the control plane CA would expire before the backup does, the platform warns you.
- Worker pools have their own Talos sysctls, `talos.sysctls`.
- Worker pools update one node at a time and bring up the replacement before they drain the old node.
- All of a virtual machine's disks go into a single Velero snapshot group. Boot order is set per disk, so a machine can boot from an attached ISO or a recovery disk.

### Networking and addresses

- IP addresses are now tenant resources. The optional `address-controller` and `metallb-iad` packages provide `IPAddressClaim`: a tenant reserves an address and assigns it to a LoadBalancer service in its cluster.
- `EndpointAttachment` binds an external address to a managed application's service, and to a virtual machine either entirely or by a list of ports.

### Databases and queues

- Kafka moves to Strimzi 1.x with Kafka 4.3 as the default, and migration 61 converts the resources.
- PostgreSQL can audit queries and connections with pgaudit.
- Redis can run as a pure cache: with `maxmemory`, an eviction policy and no snapshots to disk.
- Harbor survives the loss of a node or a zone: its request path scales out and spreads across nodes.
- Each of the twenty-plus applications accepts a `schedulingClass`, for example to place applications next to each other.

### Console, API and monitoring

- When an application release breaks, the tenant can see why: applications show a `Stalled` condition and counters of failed installs and upgrades, even without access to the HelmRelease.
- You can send metrics and logs to additional storage without turning off the built-in one.
- New alerts: `PodReplicasColocated` and `KubeNamespaceStuckTerminating`.

## Security

- Sub-tenants are now limited by their ancestors' quota for every resource they don't declare themselves. Declarations over the budget are rejected at creation time.
- Tenants no longer read application secrets directly. Credentials are read through `tenantsecrets`, which also closes a case where a bucket without users exposed every secret in the namespace to tenant members.
- Restores through Velero are limited to the namespaces of the tenant that requested them.
- Chart templates escape and validate tenant values, so they can't be used to inject YAML or shell commands.
- Fluent Bit puts parsed JSON from logs under `log_processed`, so an application's log line can no longer forge the fields used for routing and tenant isolation.
- Talos 1.14.4 on platform nodes and Talos 1.13.12 on tenant worker nodes fix a kernel vulnerability that let a KubeVirt guest escape to the host. Platform nodes need an upgrade and a reboot to get the fix.
- Tenant PostgreSQL moves to patched Debian trixie images.

## Before you upgrade

You upgrade to 1.8 from 1.7, and the list of breaking changes is long, so read the [upgrade guide for 1.8](/docs/v1.8/operations/cluster/upgrade-to-v1.8/) first. The key points:

1. All Kafka clusters must run in KRaft mode. Migration 61 stops if it finds Kafka on ZooKeeper, and it moves Kafka 3.8 and 3.9 to 4.3, after which you can't roll back in place.
2. The Cluster API upgrade is one-way and requires Kubernetes 1.33 or later on the management cluster.
3. PostgreSQL passwords move to the Credentials API, and the `<release>-credentials` secret goes away.
4. The LINSTOR and Keycloak databases migrate irreversibly.
5. Tenant worker pools restart once, and so do tenant Kafka, ClickHouse, OpenSearch, Harbor and PostgreSQL.
6. Replicas of monitoring, Redis, tenant etcd and SeaweedFS are now strictly spread across nodes. On a cluster with fewer nodes than replicas, set `scheduling.globalAppTopologySpreadConstraints` to `ScheduleAnyway` before the upgrade, or some replicas will stay Pending. Our single-node test environment needed this, and it was the only manual step: `helm upgrade` took 15 seconds, migrations 61–64 ran on their own, and 16 minutes later all 121 platform components were ready.

The general upgrade procedure is in the [documentation](/docs/v1.8/operations/cluster/upgrade/).

## Thanks to everyone who worked on this release

Cozystack 1.8 was built by [@lexfrei](https://github.com/lexfrei), [@kitsunoff](https://github.com/kitsunoff), [@scooby87](https://github.com/scooby87), [@myasnikovdaniil](https://github.com/myasnikovdaniil), [@mattia-eleuteri](https://github.com/mattia-eleuteri), [@kvaps](https://github.com/kvaps), [@androndo](https://github.com/androndo), [@lllamnyp](https://github.com/lllamnyp), [@yankawai](https://github.com/yankawai), [@IvanHunters](https://github.com/IvanHunters), [@themoriarti](https://github.com/themoriarti), [@kim0](https://github.com/kim0), [@Adham-Kiwan](https://github.com/Adham-Kiwan), [@sircthulhu](https://github.com/sircthulhu), [@batonogov](https://github.com/batonogov), [@GitNimay](https://github.com/GitNimay), [@MichelJansen91](https://github.com/MichelJansen91), [@crossRT](https://github.com/crossRT), [@kastakhov](https://github.com/kastakhov), [@opsmon](https://github.com/opsmon), [@pujitha24](https://github.com/pujitha24), [@toribru](https://github.com/toribru), [@tym83](https://github.com/tym83), [@yrahman82](https://github.com/yrahman82), [@7487](https://github.com/7487), [@anikethinge](https://github.com/anikethinge), [@AuricX](https://github.com/AuricX), [@cansentay](https://github.com/cansentay), [@harshitrwt](https://github.com/harshitrwt), [@MugunthSureshkanna](https://github.com/MugunthSureshkanna), [@rawsun007](https://github.com/rawsun007), [@somaz94](https://github.com/somaz94) and [@kvapsova](https://github.com/kvapsova).

A special welcome to the six contributors who made their first contribution to Cozystack in this release:

- [@AuricX](https://github.com/AuricX) (Razi Chaaban) fixed external-dns so it no longer enables the service source for tenants;
- [@cansentay](https://github.com/cansentay) (Can Şentay) fixed the build rules for values passed on the command line;
- [@kastakhov](https://github.com/kastakhov) (Kostiantyn Astakhov) added placement settings for RabbitMQ and Redis;
- [@MichelJansen91](https://github.com/MichelJansen91) (Michel Jansen) added Talos sysctls for worker pools;
- [@MugunthSureshkanna](https://github.com/MugunthSureshkanna) (Mugunth SureshKanna) wrote tests for SeaweedFS storage pools;
- [@rawsun007](https://github.com/rawsun007) (Roshan Ramani) taught the VPC application's README to pull its parameters from `values.yaml`.

## Links

- [Cozystack 1.8.0 release on GitHub](https://github.com/cozystack/cozystack/releases/tag/v1.8.0)
- [Full changelog](https://github.com/cozystack/cozystack/blob/v1.8.0/docs/changelogs/v1.8.0.md)
- [All changes between 1.7.0 and 1.8.0](https://github.com/cozystack/cozystack/compare/v1.7.0...v1.8.0)

## Join the community

- [Cozystack on GitHub](https://github.com/cozystack/cozystack)
- [Telegram group](https://t.me/cozystack)
- [Slack channel](https://kubernetes.slack.com/archives/C06L3CPRVN1) (get an invite at [slack.kubernetes.io](https://slack.kubernetes.io))
- [Community meeting calendar](https://calendar.google.com/calendar?cid=ZTQzZDIxZTVjOWI0NWE5NWYyOGM1ZDY0OWMyY2IxZTFmNDMzZTJlNjUzYjU2ZGJiZGE3NGNhMzA2ZjBkMGY2OEBncm91cC5jYWxlbmRhci5nb29nbGUuY29t)
