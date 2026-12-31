---
title: "Application Backup and Recovery"
linkTitle: "Backup and Recovery"
description: "Back up and restore managed applications (databases, message brokers, caches and tenant Kubernetes clusters) with BackupJob, Plan, and RestoreJob."
weight: 4
---

This guide covers backing up and restoring **Cozystack-managed applications** as a tenant user: running one-off and scheduled backups, checking status, and restoring from a backup either in place or into a separate target instance. The examples use Postgres; the [applications covered](#applications-covered) section lists every Kind the default `BackupClass` handles and what a backup of each one contains.

{{% alert color="info" %}}
**Storage and the `BackupClass` are platform-provisioned.** Cozystack ships a single cluster-scoped `BackupClass` named `cozy-default` that binds a strategy for each supported application Kind via a per-Kind `strategies[]` array; see [Applications covered](#applications-covered). You reference it by name from `BackupJob` / `Plan` / `RestoreJob`. There is no per-application `BackupClass`, and you do **not** create or supply S3 credentials, endpoints, or paths. The platform projects a credentials Secret (`cozy-backups-creds`) into your tenant namespace automatically right before each BackupJob or RestoreJob runs.

If your administrator has created additional sibling `BackupClass` resources (different retention, different storage, etc.), ask for the name and substitute it for `cozy-default` in the examples below. `BackupClass` is cluster-scoped, so you cannot list it under a tenant kubeconfig — your administrator will tell you which names are valid.

Admins follow the [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}) guide.
{{% /alert %}}

{{% alert color="warning" %}}
**Backups of databases, message brokers and caches are data-only.** Each strategy captures the application's data through the engine's or operator's native mechanism (CloudNativePG barman, mariadb-operator dumps, Altinity `clickhouse-backup`, and so on, see [Applications covered](#applications-covered)). They do **not** capture the `apps.cozystack.io/*` CR, its `HelmRelease`, chart values, or operator-managed Secrets.

To restore you must either:
- keep the source application alive and restore in place (each driver re-bootstraps data into the existing operator-managed cluster), **or**
- pre-provision an empty target application of the same Kind, then restore into it.

Backups of `Kubernetes`, `VMInstance` and `VMDisk` work differently and also capture host-side objects and volumes. For virtual machines, see [Backup and Recovery (VMs)]({{% ref "/docs/next/virtualization/backup-and-recovery" %}}).
{{% /alert %}}

## Prerequisites

- A `BackupClass` name. On a default install this is `cozy-default`, which covers every Kind listed in [Applications covered](#applications-covered). If your administrator has created a sibling class, substitute that name everywhere below.
- An existing application of one of those Kinds in your tenant namespace.
- `kubectl` and a tenant kubeconfig with the `tenant-<ns>-admin` role.

The examples below assume `tenant-user` for the tenant namespace; substitute your own.

## Applications covered

The `cozy-default` class binds these application Kinds (`apiGroup: apps.cozystack.io`):

| Kind | What a backup contains |
| --- | --- |
| `Postgres` | Database contents through CloudNativePG (Barman), with point-in-time recovery |
| `MariaDB` | Logical dump through mariadb-operator |
| `ClickHouse` | Data through the Altinity `clickhouse-backup` sidecar in the application's pods |
| `Etcd` | Snapshot through etcd-operator |
| `MongoDB` | Logical dump through the Percona operator (pbm), with point-in-time recovery |
| `Redis`, `Valkey` | RDB snapshot of the master. A Redis backup restores only into a Redis application, a Valkey backup only into a Valkey one |
| `RabbitMQ` | Broker definitions only (vhosts, users, permissions, queues, exchanges, bindings, policies), not messages. A restore merges the definitions into the target |
| `Kafka` | Topic metadata only (topics, partitions, replication factor, per-topic config), not messages, consumer offsets, ACLs or users |
| `Kubernetes` | The tenant cluster's state in its etcd DataStore, plus host-side objects (control-plane PKI Secrets, HelmReleases, and the volumes behind the cluster's PersistentVolumes) through Velero. The two parts are taken one after the other, so the backup is crash-consistent at best |
| `VMInstance`, `VMDisk` | The virtual machine or disk with its volumes, through Velero. See [Backup and Recovery (VMs)]({{% ref "/docs/next/virtualization/backup-and-recovery" %}}) |

`FoundationDB` is not bound in `cozy-default`. Its strategy is shipped, but using it takes administrator work, described in the FoundationDB caveat of [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}). Kinds that are not listed are not covered by `cozy-default`.

Some Kinds need settings on the application before a backup can run. For example, `MongoDB` backs up either to storage declared in its own `backup` values or, with `backup.useSystemBucket: true`, to the platform bucket. The per-driver details are in [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}).

## Run a backup

### One-off backup

Use a `BackupJob` for an ad-hoc backup (for example, before a risky change):

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: BackupJob
metadata:
  name: my-postgres-adhoc
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres
  backupClassName: cozy-default
```

```bash
kubectl apply -f backupjob.yaml
kubectl -n tenant-user get backupjobs
kubectl -n tenant-user describe backupjob my-postgres-adhoc
```

When the `BackupJob` reaches `phase: Succeeded`, the driver creates a `Backup` object with the same name. That name is what you reference when restoring.

Replace `Postgres` with the Kind of your application for the other drivers. The `BackupClass` (`cozy-default`) is the same, since the platform-shipped class binds a strategy for every supported Kind.

### Scheduled backup

Use a `Plan` for cron-driven recurring backups:

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: Plan
metadata:
  name: my-postgres-daily
  namespace: tenant-user
spec:
  applicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres
  backupClassName: cozy-default
  schedule:
    type: cron
    cron: "0 */6 * * *"   # every 6 hours
```

Each scheduled run creates a `BackupJob` (and, on success, a `Backup`) named after the `Plan` with a timestamp suffix.

By default a `Plan` starts a run on every tick, even while an earlier run is still going. Set `spec.concurrencyPolicy: Forbid` to have it hold a due run while a `BackupJob` it created earlier has not finished, as a Kubernetes `CronJob` with the same policy does; this is recommended for `Postgres`, where a second backup queues behind the running one. A held run starts late if none is left unfinished within five minutes of the scheduled time, and is skipped otherwise. While a run is held, or was skipped behind a `BackupJob` that has not finished yet, the `Plan`'s `Ready` condition is `False` and its `RunHeld` condition names that `BackupJob`. A `BackupJob` created 24 hours ago or earlier no longer holds the schedule. Under either policy, a run that could not be started is reported as a Warning `RunSkipped` event on the `Plan`, one event, for as long as the cluster keeps it, for the runs skipped behind the same `BackupJob`; while a run cannot be created, `Ready` is `False` with reason `RunNotCreated`.

```bash
kubectl apply -f plan.yaml
kubectl -n tenant-user get plans
kubectl -n tenant-user get backupjobs -l backups.cozystack.io/plan=my-postgres-daily
```

## Check backup status

List `BackupJob` and `Backup` resources in the namespace:

```bash
kubectl -n tenant-user get backupjobs
kubectl -n tenant-user get backups
```

Inspect a failed run:

```bash
kubectl -n tenant-user get backupjob my-postgres-adhoc -o jsonpath='{.status.message}'
kubectl -n tenant-user describe backupjob my-postgres-adhoc
kubectl -n tenant-user get events --field-selector involvedObject.name=my-postgres-adhoc
```

If `status.message` does not pinpoint the failure, hand the `BackupJob` name to your administrator and they will inspect the operator-native CR the driver created (see [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}) in the admin guide).

## Restore in place

An **in-place restore** replays the backup into the **same** application. Use this to roll back accidental deletion or corruption on a live database you intend to keep using under the same name.

{{% alert color="warning" %}}
In-place restore is **destructive**. Each driver wipes or replaces existing data on the source application; any writes since the backup point are lost. If you cannot afford to lose recent writes, use [Restore to a copy](#restore-to-a-copy) instead.
{{% /alert %}}

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: my-postgres-restore-inplace
  namespace: tenant-user
spec:
  backupRef:
    name: my-postgres-adhoc
  # targetApplicationRef omitted: driver restores into Backup.spec.applicationRef.
  # options:
  #   recoveryTime: "2026-05-01T12:00:00Z"   # Postgres only; RFC3339 PITR
```

```bash
kubectl apply -f restorejob.yaml
kubectl -n tenant-user get restorejobs
kubectl -n tenant-user describe restorejob my-postgres-restore-inplace
```

### Per-driver caveats

- **Postgres (CNPG)** — the driver deletes the live `cnpg.io/Cluster` and its PVCs, then re-bootstraps from the Barman archive. Connections drop for the duration. `spec.options.recoveryTime` (RFC3339) is supported for point-in-time recovery; omit it to restore to the latest WAL.
- **MariaDB** — the operator replays the logical dump into the live `MariaDB` via `mariadb-import`. Pre-existing tables will collide; pre-truncate the relevant schemas if your dump does not include `DROP TABLE`. The restore uses the dump the `Backup` was taken with. A `Backup` taken while another backup of the same application was running may not record which dump is its own. When storage cannot prove it either, the `RestoreJob` fails with a message that says why, because the operator would otherwise restore the newest dump of the application, which can belong to a different backup. If the newest dump is acceptable, create a new `RestoreJob` with `spec.options.bestEffortDump: true`. It restores that dump and emits a `BestEffortDump` warning event. While the dump cannot be checked because the storage is unreachable, the `RestoreJob` waits and fails at the restore deadline. Delete the waiting job before you create one with `bestEffortDump`, because a restore that is still running blocks a second restore into the same application.
- **ClickHouse** — the Altinity strategy does **not** pass `clickhouse-backup --rm`. You are responsible for dropping conflicting tables on the source before submitting the `RestoreJob`; otherwise the operation fails with a duplicate-table error.

## Restore to a copy

A **to-copy restore** replays the backup into a **different**, freshly-provisioned application of the same Kind. Use this for disaster-recovery drills, side-by-side validation, branch databases, or migrating to a new version of the upstream operator.

First, provision an empty target application with the same Kind. For example, an empty `Postgres`:

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Postgres
metadata:
  name: my-postgres-restored
  namespace: tenant-user
spec:
  # ...same shape as the source, no bootstrap data required...
```

Wait for the target to become Ready, then submit a `RestoreJob` that points at it:

```yaml
apiVersion: backups.cozystack.io/v1alpha1
kind: RestoreJob
metadata:
  name: my-postgres-restore-to-copy
  namespace: tenant-user
spec:
  backupRef:
    name: my-postgres-adhoc
  targetApplicationRef:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: my-postgres-restored
```

The source application stays untouched. Cross-namespace restores are **not** supported — `targetApplicationRef` is a local reference; the target must live in the same namespace as the `RestoreJob`.

## Limitations and lifecycle

- **Data-only scope.** Application CRs, HelmReleases, chart values, and operator-managed Secrets (e.g. `cnpg.io` superuser secret, `clickhouse-installation` users) are not captured. Pre-provision the target application before a to-copy restore.
- **Archive retention is driver-owned.** Deleting a Cozystack `Backup` CR removes the artefact reference; whether the S3 object goes with it depends on the driver:
  - CNPG: `retentionPolicy` on the strategy (admin-owned; default `30d` in the admin example).
  - MariaDB: `cleanupStrategy` on the operator-side `Backup` CR or rotation at the bucket level (admin-owned).
  - ClickHouse: on `backup.useSystemBucket: true`, deleting the `Backup` deletes its archive through the in-pod `clickhouse-backup` sidecar, and the `Backup` stays until that delete finished; an archive it cannot or must not delete is named in an `ArtifactNotDeleted` Warning Event on the `Backup` (see [ClickHouse archive cleanup]({{% ref "/docs/next/operations/services/backup-classes#clickhouse-archive-cleanup" %}})). On the application's own bucket the archive stays until removed through the sidecar's `POST /backup/delete/remote/<name>` or the bucket's lifecycle rules.
- **ClickHouse depends on the in-chart sidecar.** The Altinity strategy is a thin HTTP client; the backup itself runs inside each `chi-*` Pod via `clickhouse-backup`. Disabling `backup.enabled` on the application also disables the BackupClass flow.

## Troubleshooting

If a `BackupJob` or `RestoreJob` ends in `phase: Failed`, start with what you can see in your namespace:

```bash
kubectl -n tenant-user get backupjob my-postgres-adhoc -o jsonpath='{.status.message}'
kubectl -n tenant-user get restorejob my-postgres-restore-inplace -o jsonpath='{.status.message}'
kubectl -n tenant-user describe backupjob my-postgres-adhoc
kubectl -n tenant-user get events --field-selector involvedObject.name=my-postgres-adhoc
```

If those do not explain the failure, the next layer of diagnostics lives on the operator-native CR the driver created (`cnpg.io/Backup`, `k8s.mariadb.com/Backup`, `etcd-operator.cozystack.io/EtcdSnapshot`, or the ClickHouse strategy `Pod` logs). These resources are not reachable under the tenant kubeconfig — hand the `BackupJob` name to your administrator and they will follow [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}).

## See also

- [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}) — how administrators define strategies and `BackupClass` resources for databases and VMs.
- [Backup and Recovery (VMs)]({{% ref "/docs/next/virtualization/backup-and-recovery" %}}) — the parallel guide for VMInstance / VMDisk backups (HelmRelease + CRs + PVC snapshots).
