---
title: "Application passwords"
linkTitle: "Passwords"
description: "How managed applications issue their passwords through the credentials API, and what changes for existing applications on upgrade."
weight: 6
---

Managed applications that use the [credentials API]({{% ref "/docs/next/cozystack-api/credentials" %}}) no longer keep their passwords where tenants can read them.
Each account of such an application is a `Credential` in the tenant namespace.
A tenant administrator mints a password for it, receives it once, and passes it to the client that needs it.

This page lists the applications that work this way, what is specific to each of them, and what changes for existing applications on upgrade.
The credentials API page explains the concepts, the permissions, and how to mint and revoke with `kubectl` or the dashboard.

## Applications

| Application | `Credential` name | Stored format | Since |
|---|---|---|---|
| [PostgreSQL](#postgresql) | `postgres-<name>.<account>` | `scram-sha-256` | v1.8.0 |
| [ClickHouse](#clickhouse) | `clickhouse-<name>.<account>` | `sha256` | unreleased |
| [MariaDB](#mariadb) | `mariadb-<name>.<account>` | `mysql-native` | unreleased |
| [MongoDB](#mongodb) | `mongodb-<name>.<account>` | `plaintext` | unreleased |
| [RabbitMQ](#rabbitmq) | `rabbitmq-<name>.<account>` | `plaintext` | unreleased |
| [Redis and Valkey](#redis-and-valkey) | `redis-<name>.default`, `valkey-<name>.default` | `plaintext` | unreleased |
| [Bucket](#bucket) | `bucket-<name>.<account>` | `plaintext`, keys issued by the storage driver | unreleased |

In each `Credential` name, `<name>` is the application's name and `<account>` is the user name lowercased, with every character outside `[a-z0-9-]` replaced by `-`.
The `Credential` keeps the original user name in `spec.user`, and the mint answer returns it as `status.username`.

Applications marked unreleased are converted in the development branch of Cozystack and are not part of v1.8.
Other managed applications still generate their passwords and keep them in a Secret, as described on their pages.

For the kinds whose stored format is `plaintext`, the engine needs the password itself, so the account Secret holds it.
That Secret is still unreadable to tenants, and the password is still shown only once, in the answer to the mint.

## Upgrading to a version that converts an application

Moving an application kind to the credentials API is a breaking change: after the upgrade, its passwords cannot be read, and clients move to minted ones.
Each conversion is a numbered platform migration in two parts, listed in the section of each application below.

1. Before any application chart changes version, a pre-upgrade hook writes an account Secret for every account of every application of that kind, holding the password the account has today, in the kind's stored format.
   Clients keep logging in through the whole upgrade, and every account shows the origin `Migrated`.
2. Once the charts have switched, a Job named `cozystack-credentials-migration-<number>` in `cozy-system` waits for each release, then removes the passwords from the Secrets tenants could read.
   It waits up to 30 minutes for each release to be Ready on the new chart, leaves out a release that is not, and retries the ones left out when its pod restarts. It is removed a week after it finishes.

After the upgrade, mint a new password for every account and move each client to it.
A `Migrated` password still works, but every tenant user who could read it before the upgrade may know it.

{{% alert title="Platform migrations do not run on the default variant" color="warning" %}}
The conversions run only on a [variant]({{% ref "/docs/next/operations/configuration/variants" %}}) that sets `migrations.enabled`, as the `isp-*` variants do.
On the `default` variant, applications take the new chart without the conversion: the passwords are no longer written where tenants could read them, no account Secret is seeded, and every account shows the origin `NotIssued`.
The platform does not change the passwords already set in the databases, so save the ones your clients need before the upgrade, then mint a new password for each account and move the clients to it.
{{% /alert %}}

### When a release is left out

A release that a conversion could not convert, such as one with a user name the new chart refuses, keeps its previous chart version and its readable passwords, and its upgrades fail until the cause is fixed.
Each application's section lists what makes a release fail.

A release left out fires the `CredentialsMigrationIncomplete` alert.
The releases left out are recorded in the `credentials-migration-<number>` ConfigMap in `cozy-system`, and the log of the `cozystack-credentials-migration-<number>` Job says why.

Fix the cause, then run the second part again: delete the Job, and re-create the ServiceAccount, ClusterRole, ClusterRoleBinding and Job from the `kubectl apply` block of the migration script, with `${NAMESPACE}` set to `cozy-system` and `${image}` set to the image the migration hook ran.
The scripts are in the [cozystack repository](https://github.com/cozystack/cozystack/tree/main/packages/core/platform/images/migrations/migrations), one file per migration number.
The alert clears once a run leaves no release out.

### Downgrade and rollback

Downgrading the platform to a version before a conversion is not supported: the previous chart generates a new password for every account.
A manual `helm rollback` of one release to a revision from before the conversion is undone at the next reconcile.
Meanwhile, the old revision may show or apply a password that is no longer the minted one; mint again once the release is back.

## PostgreSQL

Each entry under `users` in a [PostgreSQL]({{% ref "/docs/next/applications/postgres" %}}) application is an account.
The account Secret stores only the SCRAM-SHA-256 verifier of the password, and CloudNativePG applies it to the role within seconds of a mint or a revoke.

### Get a password

List the accounts of the application `orders`:

```bash
kubectl -n tenant-acme get credentials.core.cozystack.io
```

```console
NAME                  APPLICATION       USER   ORIGIN      AGE
postgres-orders.web   Postgres/orders   web    NotIssued   3m
```

Mint a password for `web`:

```bash
kubectl create --raw "/apis/core.cozystack.io/v1alpha1/namespaces/tenant-acme/credentials/postgres-orders.web/mint" \
  -f <(echo '{"apiVersion":"core.cozystack.io/v1alpha1","kind":"CredentialRequest"}') | jq -r .status.password
```

Or open the application in the dashboard, go to the **Credentials** tab, and select **Generate password** next to the user.

A user added to an existing application has no password until the first mint: its origin is `NotIssued`.
Wait a few seconds after a mint before the first login, or retry it, while CloudNativePG applies the new verifier.

### What PostgreSQL does differently now

- `users.<name>.password` is ignored, and setting it draws a warning from the API.
- A password changed inside PostgreSQL, with `ALTER ROLE ... PASSWORD`, is reverted by CloudNativePG to the verifier in the account Secret. Mint instead.
- The `<release>-credentials` Secret is gone. No tenant role can read a password any more.
- The database owner `app`, which CloudNativePG creates when it bootstraps the cluster, becomes an account when `app` is declared under `users`. Its password then comes from a mint like any other.
- `users.<name>.createRole: true` is refused. CloudNativePG revokes every role membership a managed role does not declare, including the one PostgreSQL gives a `CREATEROLE` user in each role it creates, so such a role could not be reconciled.
- User names that PostgreSQL or CloudNativePG reserve (`postgres`, `streaming_replica`, `pg_*`, `cnpg_*`), the names of the per-database roles (`<database>_admin`, `<database>_readonly`), and two user names that map to the same account name are refused.

### Restore into a new application

Roles restored from a backup keep the password verifiers of the source until their account Secrets are applied.
The accounts of the new application start as `NotIssued`: mint a password for each of them, and retry the first login until it succeeds.

### Upgrade to v1.8

PostgreSQL is converted by platform migration 64, as described in [Upgrading to a version that converts an application](#upgrading-to-a-version-that-converts-an-application).
Its Job, `cozystack-credentials-migration-64`, deletes each release's `<release>-credentials` Secret once the release runs the new chart.

Before the upgrade:

- Set `users.<name>.createRole` to `false` in every PostgreSQL application, and move the role management it served to another tool. The conversion leaves out a release that still sets it.
- Find the clients and tools that write `users.<name>.password`, such as Terraform configurations. The value is ignored from now on.

## ClickHouse

Each entry under `users` in a [ClickHouse]({{% ref "/docs/next/applications/clickhouse" %}}) application is an account.
The account Secret stores the SHA-256 digest of the password.
The ClickHouse operator reads no Secrets, so the platform passes the digest into the release's values, and a mint or a revoke takes effect with the next Helm upgrade of the release, about a minute later.
The upgrade restarts nothing.
A mint on a suspended or failing release is accepted and takes effect once the release upgrades again.

- `users.<name>.password` is ignored, and setting it draws a warning from the API.
- `<release>-credentials` keeps only the platform's `backup` account and is hidden from tenants.
- The user names `backup`, `default` and `clickhouse_operator` are reserved for the platform and refused.
  So are user names that do not map to a valid account name and two names that map to the same account name.

### Upgrade

ClickHouse is converted by platform migration 65.

- The migration suspends every ClickHouse release until the new cozystack-controller and cozystack-api run, then resumes it. On a test cluster the hold lasted 19 minutes. While it lasts, ClickHouse applications cannot be changed or deleted.
- Its Job removes the tenant passwords from `<release>-credentials` and rotates the `backup` password once, because tenants could read it. Each ClickHouse instance restarts once for that rotation.
- A release with a user named `backup`, `default` or `clickhouse_operator` is left out. Rename the user before the upgrade, and update the clients that log in as it.

## MariaDB

Each entry under `users` in a [MariaDB]({{% ref "/docs/next/applications/mariadb" %}}) application is an account.
The account Secret stores the `mysql_native_password` hash of the password, and mariadb-operator applies it within seconds of a mint or a revoke.

- `users.<name>.password` is ignored, and setting it draws a warning from the API. A `users.root` entry is ignored as before.
- A password changed inside MariaDB, with `ALTER USER` or `SET PASSWORD`, is reverted by the operator. Mint instead.
- `root` is the platform's account. It stays in `<release>-credentials`, which tenants can no longer read.
- A user name longer than 63 characters, one that starts or ends with a character other than a letter or a digit (such as `_backup`), and two names that map to the same account name (such as `a.b` and `a-b`) are refused.
- Removing a user from `users` drops the user from MariaDB.

### Upgrade

MariaDB is converted by platform migration 66.
Its Job removes the tenant passwords from `<release>-credentials` and keeps `root` there.

The `root` password is not rotated by the conversion.
Tenants who could read `<release>-credentials` before the upgrade may know it, and it keeps working until a platform administrator rotates it.

A release with a user name the new chart refuses is left out until the user is renamed.

## MongoDB

Each entry under `users` in a [MongoDB]({{% ref "/docs/next/applications/mongodb" %}}) application is an account.
MongoDB computes its SCRAM verifiers itself, so the account Secret holds the password.
The Percona operator applies a mint or a revoke within seconds, without restarting anything.

- `users.<name>.password` is ignored, and setting it draws a warning from the API.
- The per-user Secrets `<release>-user-<name>` are removed.
- `databaseAdmin` is the platform's account. `<release>-credentials`, which holds its password and connection string, is no longer readable by tenants. Build the connection string of a declared user from the service address on the application page and a minted password.
- Removing a user from `users` drops the user from MongoDB on the next upgrade of the release. That step needs a writable primary within five minutes, or the upgrade fails.
- A user name that collides with a system user (`backup`, `clusterAdmin`, `clusterMonitor`, `databaseAdmin`, `userAdmin`), maps to an invalid account name (such as `_backup`), is longer than 63 characters, or maps to the same account name as another user is refused.

### Upgrade

MongoDB is converted by platform migration 67.
Its source is the per-user `<release>-user-<name>` Secrets, and its Job deletes any of them that Helm leaves behind.

Before the upgrade, move every client that logs in as `databaseAdmin` to a user declared under `users`: tenants lose access to that login, which was their only administrator account.
The `databaseAdmin` password is not rotated, so it keeps working for anyone who read it before the upgrade.

## RabbitMQ

Each entry under `users` in a [RabbitMQ]({{% ref "/docs/next/applications/rabbitmq" %}}) application is an account.
The broker hashes passwords itself, so the account Secret holds the password, and messaging-topology-operator applies a mint or a revoke within seconds.

- `users.<name>.password` is ignored, and setting it draws a warning from the API.
- The per-user Secrets are removed.
- `<release>-default-user`, the administrator login of the cluster operator, is no longer readable by tenants. Chart users carry no tags, so tenants have no administrator login and no access to the management UI.
- On a new application, and when a user is added, the first attempt to create the user fails because its account Secret does not exist yet. It converges on the retry about half a minute later.

### Upgrade

RabbitMQ is converted by platform migration 68.
Its Job deletes any per-user Secret Helm leaves behind and hides `<release>-default-user` from tenants.

Before the upgrade, move clients that log in with the `<release>-default-user` administrator, or use the management UI, to a declared user.
The administrator password is not rotated, so it keeps working for anyone who read it before the upgrade.

## Redis and Valkey

A [Redis]({{% ref "/docs/next/applications/redis" %}}) or [Valkey]({{% ref "/docs/next/applications/valkey" %}}) application with `authEnabled` has one account, the `default` user.
Its `Credential` is `redis-<name>.default` or `valkey-<name>.default`, and the account Secret holds the password.

- A mint applies the new password at once on the running servers, with no restart and no failover.
- Every mint and revoke disconnects all client connections, so no session opened with the old password stays open. Clients reconnect with the new password.
- Replication, the Sentinels, the probes and the metrics exporter use an internal account of their own, `rf-internal`, so a mint does not affect them. Backups use the `default` password from the account Secret.
- ACL users created at runtime are deleted within seconds, so no other login survives a revoke.
- The `<release>-auth` Secret is gone.

### Upgrade

Redis is converted by platform migration 69 and Valkey by migration 70.
Both seed the account Secret from `<release>-auth`, so the password does not change on upgrade.

- The migrations suspend the releases until the new redis-operator runs, then resume them. On a test cluster the hold lasted 17 minutes.
- Each existing instance then rolls its pods once, through a controlled failover. On a test cluster writes failed for about 15 seconds.
- ACL users created at runtime are removed.

## Bucket

Each tenant user under `users` in a [Bucket]({{% ref "/docs/next/applications/bucket" %}}) is an account.
The storage driver issues S3 keys itself, so a mint asks it for a new key pair rather than generating a password:
the platform re-creates the user's `BucketAccess` and returns the new keys once.
In the mint answer, `status.accessKeyID` is the access key and `status.password` is the secret key.
Every mint changes both keys, and the previous pair stops working within seconds.

- A mint waits up to 60 seconds for the driver. If it runs out, the API answers with a timeout error and shows no keys. The previous keys are already revoked by then, so mint again.
- A revoke deletes the user's `BucketAccess`, and the user has no working keys until the next mint.
- Changing a user's `readonly` or `storagePool` re-creates its `BucketAccess`, which the history records as a revoke. Mint new keys afterwards.
- `<bucket>-<user>-credentials` keeps only the bucket name and the endpoint, and no keys.
- A user with `platform: true`, such as the `system` user of the backup bucket, is not an account: its keys stay in `<bucket>-<user>-credentials`, which no tenant can read. Clearing `platform` revokes its keys and makes it an account.
- A user name that maps to an invalid account name, is longer than 63 characters, or maps to the same account name as another user is refused.

{{% alert color="info" %}}
The `<bucket>-<user>-credentials` Secret is rendered from the grant the storage driver writes.
If the bucket's release is installed before the driver grants access, the Secret is not rendered until the release is upgraded again.
A fix that renders it once the grant exists, [cozystack/cozystack#5517](https://github.com/cozystack/cozystack/pull/5517), is pending.
{{% /alert %}}

### Upgrade

Bucket is converted by platform migration 71, in one part.
It keeps each existing user's `BucketAccess`, so the existing keys keep working until the first mint, and it removes the keys from the tenant-readable `<bucket>-<user>-credentials`.
It marks the backup bucket's `system` user as `platform`.

Before the upgrade, find the clients that read `accessKey` and `secretKey` from `<bucket>-<user>-credentials`: after the upgrade they get their keys from a mint.
