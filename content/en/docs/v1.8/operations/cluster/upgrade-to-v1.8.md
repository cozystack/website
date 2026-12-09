---
title: "Upgrading from v1.7 to v1.8"
linkTitle: "Upgrading to v1.8"
description: "What changes when a Cozystack v1.7 cluster is upgraded to v1.8, and what has to be done before and after the upgrade."
weight: 10
---

Cozystack v1.8 changes the behaviour of running clusters in several places. This page lists those changes for a cluster that runs v1.7.4, the latest v1.7 patch release, and the action each one needs. A cluster on an earlier v1.7 patch release also goes through the changes listed in [From an earlier v1.7 patch release](#from-an-earlier-v17-patch-release). A cluster on v1.6 or earlier is upgraded to v1.7 first; see [Upgrading from v1.6 to v1.7]({{% ref "/docs/v1.8/operations/cluster/upgrade-to-v1.7" %}}).

The upgrade itself follows the usual procedure in [Upgrading Cozystack]({{% ref "/docs/v1.8/operations/cluster/upgrade" %}}). Read this page first: several actions have to be taken before the upgrade starts, because the platform refuses to upgrade until they are done, or because once it runs it is too late to act on them.

{{% alert title="Platform migrations do not run on the default variant" color="warning" %}}

On every `isp-*` variant the v1.8 platform release runs platform migrations 61 to 64 as a pre-upgrade hook, before any package moves to its new chart. The [`default`]({{% ref "/docs/v1.8/operations/configuration/variants#default" %}}) variant runs none, so on such a cluster the steps those migrations take are yours, before the upgrade. Each one is the script `/migrations/<N>` in the release's `platform-migrations` image; [Migration 61 on the default variant](#migration-61-on-the-default-variant) describes the run that a cluster with the Kafka operator cannot skip.

{{% /alert %}}

## Before you upgrade

- The management cluster runs Kubernetes v1.33 or newer. See [Kubernetes versions](#kubernetes-versions).
- Every Kafka application runs on KRaft, its clients are Kafka 2.1 or newer, and no topic sets a setting Kafka 4 removed. See [Kafka 4 and Strimzi 1.x](#kafka-4-and-strimzi-1x).
- Kafka applications with `external: true`: decide how their external clients get credentials. See [External access to Kafka](#external-access-to-kafka).
- Replicas that share a node through node-local volumes: list them and move them. See [Hard node spreads](#hard-node-spreads).
- PostgreSQL releases that set `users.<name>.createRole: true`: set it to `false`. See [PostgreSQL passwords](#postgresql-passwords).
- Platform Keycloak with encrypted fields: set `encryption.deksetSecretName`. See [Keycloak](#keycloak).
- Tenant Kubernetes pools on Proxmox, and pools that set only one of `resources.cpu` and `resources.memory`: change them as described in [Tenant Kubernetes clusters](#tenant-kubernetes-clusters).
- Plan for every tenant Kubernetes worker pool, every Kafka cluster, and every ClickHouse and Harbor instance to roll once.
- Clients that read PostgreSQL passwords from `<release>-credentials` and tenant users who read application Secrets directly need to change how they read them. See [PostgreSQL passwords](#postgresql-passwords) and [Secrets for tenant users](#secrets-for-tenant-users).

## Platform migrations

| Migration | What it does |
|---|---|
| 61 | Converts the Strimzi custom resources to the `kafka.strimzi.io/v1` API and moves every Kafka application on `v3.8` or `v3.9` to `v4.3`. Refuses to proceed while any Kafka lacks confirmed KRaft state. See [Kafka 4 and Strimzi 1.x](#kafka-4-and-strimzi-1x). |
| 62 | Hands the six snapshot CRDs over to the snapshot-controller release, and deletes the `groupsnapshot.storage.k8s.io` CRDs the previous release served only as `v1alpha1` when they hold no objects. A CRD that still holds objects is left alone and recorded on the `cozystack-version` ConfigMap in `cozy-system`. |
| 63 | Reports the tenant Kubernetes clusters that stay on a shared tenant etcd. It changes nothing. See [Tenant Kubernetes clusters](#tenant-kubernetes-clusters). |
| 64 | Converts PostgreSQL accounts to platform-minted credentials: it writes each account's Secret from the password the release has now, so clients keep logging in through the upgrade, and starts the `cozystack-credentials-migration-64` Job, which finishes the conversion per release once its chart has switched. See [PostgreSQL passwords](#postgresql-passwords). |

On a test upgrade from v1.7.4 the migration hook ran 61 to 64 in about a minute, the `cozystack-credentials-migration-64` Job finished about seven minutes later, and every HelmRelease was Ready about 20 minutes after the installer upgrade started.

## Kubernetes versions

The management cluster has to run Kubernetes v1.33 or newer. The Cluster API core and kubeadm bootstrap charts in v1.8 declare `kubeVersion: ">=1.33.0-0"`, so on an older cluster Helm refuses to install them and the upgrade stops there. Upgrade the management cluster's Kubernetes first. The release is tested on v1.33.12; the Talos v1.14 line it ships supports Kubernetes 1.33 to 1.37, per the [Talos support matrix](https://docs.siderolabs.com/talos/v1.14/getting-started/support-matrix).

Tenant Kubernetes clusters keep the versions v1.7 offered: `v1.31` to `v1.35`, with `v1.35` the default.

Cluster API moves to v1.14.4 and the Cluster API operator to v0.30.0. A cluster installed with the older core and kubeadm bootstrap providers is taken through v1.13.8 first. Cluster and Machine resources are stored as `v1beta2` and `v1beta2` becomes the preferred version, so a client that relies on `v1beta1` fields has to ask for that version explicitly. The operator no longer serves `operator.cluster.x-k8s.io/v1alpha1`. The move is one-way: there is no downgrade.

## Kafka 4 and Strimzi 1.x

Cozystack v1.8 runs Kafka on Strimzi 1.3, which runs neither ZooKeeper nor Kafka 3.x. Kafka applications move to Kafka 4.3; `v4.2` is the other version on offer. Strimzi rolls every Kafka cluster once.

Before the upgrade:

- Every Kafka has to run on KRaft. A ZooKeeper-based instance had to reach KRaft on v1.7, which carries the ZooKeeper to KRaft migration; see [Kafka moves to KRaft]({{% ref "/docs/v1.8/operations/cluster/upgrade-to-v1.7#kafka-moves-to-kraft" %}}). On every variant, the platform upgrade refuses to switch package sources while Strimzi still serves `v1beta2` and any Kafka lacks confirmed KRaft state. A Kafka counts as confirmed when it reports a nonempty `kafkaMetadataVersion` and either `kafkaMetadataState: KRaft` or, without a state, `Ready=True`. A `kafkaMetadataState` other than `KRaft`, a ZooKeeper section or a missing status blocks the upgrade, and the error names the reason for each Kafka.
- Kafka 4 no longer accepts clients older than Kafka 2.1: upgrade such clients first.
- Kafka 4 removed the `message.format.version`, `message.downconversion.enable` and `message.timestamp.difference.max.ms` topic settings, and requires `segment.bytes` of at least 1048576 (1 MiB) where Kafka 3.x accepted much smaller values. A broker whose log holds a topic below that does not start. The platform upgrade refuses to start while a Kafka application sets one of them, migration 61 refuses while a KafkaTopic does, and the new chart refuses to render such a topic, so remove those settings and raise `segment.bytes` in the `config` of every topic. A topic created through the Kafka admin API without a KafkaTopic is not visible to these checks.
- Take a backup. Neither lowering `version` on a running cluster nor rolling the application back to an earlier chart is supported: Strimzi refuses an in-place downgrade of the KRaft metadata version.

During the upgrade, migration 61 checks the Kafkas, their topics and every Strimzi object, and refuses with the name and reason of each one it cannot move. It then stops the Strimzi operators, converts every Strimzi object to `kafka.strimzi.io/v1` with a Job from `quay.io/strimzi/operator:0.51.0`, pinned by digest, and moves every application on `v3.8` or `v3.9` to `v4.3`; Strimzi then rolls the brokers onto Kafka 4.3. A cluster that cannot reach quay.io needs that image mirrored under the same name and digest before the upgrade. Until the new kafka chart arrives, the HelmRelease of every application moved to `v4.3` reports a values error, because the old chart accepts only `v3.8` and `v3.9`; it clears once the platform upgrade reaches the chart. The `kafkamirrormakers.kafka.strimzi.io` CRD, which MirrorMaker 1 used, is left as it is.

On a test upgrade from v1.7.4, a Kafka 3.9 application on KRaft moved to Kafka 4.3.1 on Strimzi 1.3.1 with its topics and messages intact.

### Migration 61 on the default variant

On the `default` variant, run migration 61 by hand before the platform upgrade, on every cluster that has the kafka-operator package installed, through the `paas` bundle or `bundles.enabledPackages`, even one that runs no Kafka: the Strimzi CRDs list `v1beta2` in their stored versions whether or not any object exists, and the platform upgrade refuses to start while they do. Run `/migrations/61` from the release's `platform-migrations` image with cluster-admin credentials. The run can be repeated after a failure.

From the moment the run stops the Strimzi operators until the platform upgrade, a broker Pod that is evicted or deleted is not recreated, so upgrade the platform right after the run.

The run stamps platform version 62 in the `cozystack-version` ConfigMap of `cozy-system`, and the migration runner starts from that stamp: if the cluster later moves to an `isp-*` variant, the platform migrations numbered below 62 do not run there.

To run the script outside the image, take `packages/core/platform/images/migrations/migrations/61` from the release source together with the `lib/` directory next to it. It needs `kubectl`, `jq`, `gzip` and `base64`, and `STRIMZI_CRD_FILE` pointing at `strimzi-crds-0.51.0.yaml` from the [Strimzi 0.51.0 release](https://github.com/strimzi/strimzi-kafka-operator/releases/tag/0.51.0).

### External access to Kafka

The external listener (port 9094, enabled by `external: true`) no longer accepts anonymous clients: it accepts only clients that authenticate with SCRAM-SHA-512 as one of the application's `users`. The internal listener is unchanged. For a user `app` of the application `events`, the chart creates the `KafkaUser` `kafka-events.app`, and the Strimzi User Operator writes its generated password to the Secret of the same name in the application's namespace, under the keys `password` and `sasl.jaas.config`. The username is the Secret's name. A client needs:

```properties
bootstrap.servers=<external address of kafka-events-kafka-external-bootstrap>:9094
security.protocol=SASL_SSL
sasl.mechanism=SCRAM-SHA-512
sasl.jaas.config=<the sasl.jaas.config key of the Secret kafka-events.app>
ssl.truststore.type=PEM
ssl.truststore.location=/path/to/ca.crt
```

`ca.crt` comes from the Secret `kafka-events-cluster-ca-cert`. With `tls.enabled: false`, use `security.protocol=SASL_PLAINTEXT` and no truststore.

The upgrade turns on SCRAM-SHA-512 and creates the declared `users` in the same step, so there are two ways through it for an application with external clients.

**Maintenance window.** Declare the `users` and upgrade. External clients are refused from the moment the brokers restart with authentication on until they are given their Secret and the settings above.

**Credentials staged ahead.** The User Operator of v1.7 already creates SCRAM credentials for any `KafkaUser`, even while the listener does not ask for them. Before the upgrade, a cluster administrator creates, for each user, the `KafkaUser` the new chart will render, with the metadata Helm needs to adopt it:

```yaml
apiVersion: kafka.strimzi.io/v1beta2
kind: KafkaUser
metadata:
  name: kafka-events.app
  namespace: <namespace>
  labels:
    strimzi.io/cluster: kafka-events
    app.kubernetes.io/managed-by: Helm
  annotations:
    meta.helm.sh/release-name: kafka-events
    meta.helm.sh/release-namespace: <namespace>
spec:
  authentication:
    type: scram-sha-512
```

v1.7 serves only `kafka.strimzi.io/v1beta2`; the API conversion of the platform upgrade carries the object over to `v1`. The administrator then hands each client its Secret and the settings above, kept ready but not applied: a client that offers SASL to the old listener is refused. Then the same `users` are declared in the application and the platform upgraded. Helm adopts the existing `KafkaUser`, so the password does not change, and each client switches to its new settings once the brokers have restarted.

## Hard node spreads

v1.8 spreads the replicas of some workloads over nodes with `whenUnsatisfiable: DoNotSchedule`: the VictoriaMetrics vmstorage and vmselect, VictoriaLogs vlstorage and VictoriaTraces vtstorage replicas, Alertmanager, the data pods and sentinels of Redis, Valkey and Harbor's Redis, and SeaweedFS masters. v1.7 did not keep two replicas of these workloads off the same node. Tenant etcd members have spread the same way since v1.7.2, for members created after that upgrade.

A replica whose volume is pinned to a node, as every volume of the `local` StorageClass is, cannot move when that node already runs another replica of the same workload. After the upgrade it stays Pending with `didn't match pod topology spread constraints` and `didn't match PersistentVolume's node affinity`, and its HelmRelease and application still report Ready. A VMCluster in that state stops its rollout with `updateStatus: expanding`, so vmselect and vminsert keep their old spec and the metrics sit on one vmstorage. Of the workloads above, vmstorage, vmselect and the Redis and Valkey data pods carry node-local volumes on a default install; vlstorage and vtstorage do too when their `storageClassName` is changed from `replicated` to a node-local class. The others just reschedule. A cluster with fewer usable nodes than replicas stalls the same way.

Before the upgrade, list the workloads with two or more replicas on node-local volumes on the same node. The node comes from the PersistentVolume, so a replica that is already Pending is listed too:

```sh
tmp=$(mktemp -d)
kubectl get pv -o json > "$tmp/pv.json"
kubectl get pods --all-namespaces -o json > "$tmp/pods.json"
jq -rn --slurpfile pv "$tmp/pv.json" --slurpfile pods "$tmp/pods.json" '
  ($pv[0].items
    | map(select(.spec.claimRef != null)
          | {key: "\(.spec.claimRef.namespace)/\(.spec.claimRef.name)",
             value: [.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?
                     | select(.key == "linbit.com/hostname") | .values] | add})
    | map(select(.value != null and (.value | length) == 1))
    | map({key, value: .value[0]}) | from_entries) as $pinned
  | $pods[0].items[] | . as $pod
  | [.spec.volumes[]?.persistentVolumeClaim.claimName | select(. != null)
     | "\($pod.metadata.namespace)/\(.)" | $pinned[.] | select(. != null)] | unique[]
  | (if ($pod.metadata.ownerReferences[0].kind // "") == "EtcdMember"
     then "EtcdCluster/\($pod.metadata.labels["app.kubernetes.io/instance"] // "?")"
     else "\($pod.metadata.ownerReferences[0].kind // "-")/\($pod.metadata.ownerReferences[0].name // $pod.metadata.name)" end) as $owner
  | "\($pod.metadata.namespace) \($owner) \(.)"' \
  | sort | uniq -c | awk '$1 >= 2'
rm -rf "$tmp"
```

Each line is `<count> <namespace> <workload> <node>`. To move one of those replicas, before or after the upgrade, delete its PersistentVolumeClaim and then its Pod:

```sh
kubectl --namespace <namespace> delete pvc <claim of the replica> --wait=false
kubectl --namespace <namespace> delete pod <replica pod>
```

The StatefulSet recreates both, and the new volume is created on a node the spread allows. The replica comes back with an empty volume:

- vmstorage with `replicationFactor: 2`, the default, loses no data, because every sample is on both replicas. On a test upgrade the replica moved within seconds, the VMCluster finished its rollout about 15 minutes later, and queries over the time before the upgrade returned what they had returned before.
- vmselect loses only its cache.
- vlstorage loses the logs on that volume.
- A Redis or Valkey replica resyncs from its master; deleting the master's Pod makes Sentinel fail over first.
- For an etcd member, check that the member is healthy and that the operator replaces a member that comes back empty before doing it on a live cluster.

Never delete the volume of a primary or of the last copy of the data.

To keep the permissive scheduling of v1.7 instead, set `scheduling.globalAppTopologySpreadConstraints` on the platform Package before the upgrade to a `topologySpreadConstraints` list with `maxSkew: 1`, `topologyKey: kubernetes.io/hostname` and `whenUnsatisfiable: ScheduleAnyway`. The override applies to every chart that reads it, and it also unblocks an upgrade that has already stalled on a spread without deleting any volume. SeaweedFS masters take `master.topologySpreadPolicy: soft` instead, for clusters where tainted or otherwise unusable nodes would leave a master Pending.

## Tenant Kubernetes clusters

A tenant Kubernetes cluster created on v1.8 gets an etcd of its own, with its own EtcdCluster and Kamaji DataStore. An existing cluster keeps the DataStore its control plane already names, which is the tenant's shared etcd for clusters created before v1.8. Migration 63 lists those clusters in its log and changes nothing: moving a cluster off the shared etcd is a Kamaji datastore migration, which freezes the cluster's writes while it copies and needs every worker kubelet restarted, so it is a decision per cluster and not part of the upgrade.

Every worker pool rolls once:

- The default Talos of tenant workers moves to v1.13.12, and the default golden worker image is renamed to `talos-worker-<schematicID>-v1.13.12`.
- Worker disks gain the labels the WorkloadMonitor reads, which replaces every KubeVirt worker VM once. The rollout adds a new worker before it removes an old one, so the cluster needs room for the extra VMs.
- Pods on the old workers are evicted, Pods that no controller owns are not recreated, and anything stored only on a worker's local disk is lost.

Some pools need a change before the upgrade:

- A Proxmox pool whose `proxmox.templateTags` still selects a `talos-v1.13.6` template fails to render, with an error that names the template to build, until it selects a template for the Talos version the pool runs.
- A pool whose `resources` sets only `cpu` or only `memory` is refused. A pool with `instanceType: ''` and only `resources.memory` needs `resources.cpu` added, which renames its machine template and replaces its workers once.

## PostgreSQL passwords

PostgreSQL passwords are issued through the credentials API. After the upgrade they are no longer readable from `<release>-credentials`, and `users.<name>.password` in the application's values is ignored. Existing passwords keep working through the upgrade: migration 64 carries each one into the account's Secret. A new password is minted on the user's Credential by a tenant administrator, is shown once, and applies within seconds; switch clients to minted passwords after the upgrade.

A release that sets `users.<name>.createRole: true` is not converted. It raises the `CredentialsMigrationIncomplete` alert and fails its upgrades until the flag is set to `false`, so set it to `false` before the upgrade.

## Keycloak

The KMS proxy in front of the platform Keycloak now requires `encryption.deksetSecretName` unless `encryption.fields` is `disabled`; the platform render fails without it. Keycloak moves to 26.8.2, which migrates its database and cannot be rolled back to 26.6. A custom login theme that overrides `social-providers.ftl` needs a check against the redesigned identity-provider buttons.

## Storage

LINSTOR moves to the piraeus-operator 2.12.1 release, whose LINSTOR 1.35 migrates its database on start. After the upgrade, an earlier piraeus-operator or LINSTOR cannot run on it. snapshot-controller moves to v8.7.0 and serves VolumeGroupSnapshots as `groupsnapshot.storage.k8s.io/v1beta2`; see migration 62 under [Platform migrations](#platform-migrations).

## Secrets for tenant users

Tenant users lose direct read access to application Secrets through the per-application dashboard Roles. They read the credentials of their applications with `kubectl get tenantsecrets` instead of `kubectl get secrets`.

## Logs and metrics

Fluent Bit nests the fields it parses from a JSON log line under `log_processed` instead of merging them into the record root. External dashboards and LogsQL queries that read those fields from the root have to be updated.

Series scraped from Pods that carry application lineage labels gain the `apps_cozystack_io_application_group`, `apps_cozystack_io_application_kind` and `apps_cozystack_io_application_name` labels. Each such series becomes a new series at the upgrade: graphs show a break at the rollout, queries over a range that spans it see two series per Pod, and the `for:` timers of alerts on those series restart.

## Smaller changes

- Redis renders its defaults for `maxmemory`, the eviction policy and snapshots explicitly, which resets values set by hand with `CONFIG SET`.
- ClickHouse instances roll once.
- Harbor rolls its request path once, and its inner registry gets its own credential, so core, jobservice and registry roll together.
- Memory values below `1Mi` in an application's `resources` are refused.
- Bucket workloads are named `bucket-<name>` instead of `bucket-bucket-<name>`, so they are replaced on upgrade and a bucket appears twice in a usage report that spans the upgrade. Buckets gain `publicRead`, and the COSI driver moves to v0.5.0.

## From an earlier v1.7 patch release

These changes shipped in v1.7 patch releases. A cluster that has not reached that patch release goes through them during the upgrade to v1.8.

From v1.7.2:

- The platform's own PostgreSQL databases (Keycloak, Harbor, Grafana, Alerta, SeaweedFS) move to 17.12, each with an interruption of a few minutes while its primary restarts.
- The barman-cloud sidecar of PostgreSQL carries a CPU limit of one core, so in a tenant with a CPU quota each PostgreSQL instance Pod counts 750m more against `limits.cpu`.
- A five-field PostgreSQL `backup.schedule` such as `0 2 * * *` has its standard cron meaning, which moves a release that sets one from hourly to daily backups.
- OpenSearch instances roll once.
- Tenant etcd members created after the upgrade spread over nodes with `DoNotSchedule`; see [Hard node spreads](#hard-node-spreads).

From v1.7.4:

- Tenant PostgreSQL moves to 18.7, 17.12, 16.16, 15.20 and 14.25 on images built on Debian trixie (`standard-trixie`), which rolls every instance. PostgreSQL 13 has no fixed release and stays on 13.22. An instance created on a Debian bullseye image is checked before it moves, and stays on its current image while it depends on a collation other than C, POSIX or builtin: glibc and ICU on the new image sort text differently. The `allowCollationChange` parameter on the [PostgreSQL application]({{% ref "/docs/v1.8/applications/postgres" %}}) page describes how to leave that state.
