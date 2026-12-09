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

In each `Credential` name, `<name>` is the application's name and `<account>` is the user name lowercased, with every character outside `[a-z0-9-]` replaced by `-`.
The `Credential` keeps the original user name in `spec.user`, and the mint answer returns it as `status.username`.

Other managed applications still generate their passwords and keep them in a Secret, as described on their pages.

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
