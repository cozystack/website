---
title: Credentials API
linkTitle: Credentials
description: "How Cozystack issues the passwords of managed application accounts: the Credential resource and its mint and revoke subresources"
weight: 20
---

## Overview

The credentials API issues the passwords of managed application accounts.
Each account is a `Credential` in the tenant namespace, served by the Cozystack API in `core.cozystack.io/v1alpha1`.
A **mint** on a `Credential` generates a new password, returns it once in the response, and replaces the previous password.
A **revoke** replaces the password with a random one that nobody receives, so nobody can log in as that account until the next mint.

Nobody can read a minted password back: neither the application, nor a Secret a tenant can see, nor the dashboard holds it.
For engines that check passwords against a verifier, such as PostgreSQL's SCRAM-SHA-256, the platform stores only the verifier.
A password that is lost or leaked is replaced by minting again.

The application kinds that use the API, and how each of them names and applies its accounts, are listed in [Application passwords]({{% ref "/docs/next/applications/passwords" %}}).

### What changed

Before the credentials API, the chart of each database generated passwords at render time and kept them in a `<release>-credentials` Secret.
Every tenant user from the `use` role up, and the ServiceAccount of every parent tenant, could read that Secret at any time, and nothing recorded who did.
A leaked password had no platform path to rotation: a change made inside the database was undone by the next reconcile.

For an application kind that uses the credentials API:

- Passwords can no longer be read. An administrator mints one and passes it to the client that needs it.
- Passwords cannot be set in the application's values. A `password` key under `users` is ignored, and the API answers with a warning.
- Rotating a password is a mint, and taking it away without issuing a new one is a revoke. Both take effect within seconds, without a redeploy.
- Each `Credential` records who changed its password and when.

## Concepts

### Credential

A `Credential` is the record of one account. It carries no password and no stored form of one:

```yaml
apiVersion: core.cozystack.io/v1alpha1
kind: Credential
metadata:
  name: postgres-orders.web
  namespace: tenant-acme
  resourceVersion: "48213"
spec:
  application:
    apiGroup: apps.cozystack.io
    kind: Postgres
    name: orders
  user: web
status:
  password:
    origin: Minted
    at: "2026-12-02T09:14:07Z"
    by: jane@example.org
  history:
  - operation: Mint
    at: "2026-12-02T09:14:07Z"
    by: jane@example.org
  - operation: Mint
    at: "2026-11-20T16:02:51Z"
    by: bob@example.org
```

- `spec` names the application and the account (`user`) as the application declares it. It is derived from the application and read-only.
- `status.password` says where the live password came from: its `origin`, and when (`at`) and by whom (`by`) it was set.
- `status.history` holds the last ten operations on the account, newest first: `Create`, `Migrate`, `Mint` or `Revoke`.
- `metadata.resourceVersion` changes with every operation on the account. A mint or a revoke can be made conditional on it; see [Concurrent mints](#concurrent-mints).

The `origin` is one of:

| Origin | Meaning |
|---|---|
| `NotIssued` | The platform created the account with a random password that was shown to nobody. Nobody can log in until someone mints. |
| `Migrated` | The account kept the password it had before its application kind moved to the credentials API. Tenants could read that password, so replace it with a mint. |
| `Minted` | The password was returned once, to the caller of the mint named in `by`. |
| `Revoked` | The password is random and was discarded. Nobody holds a working one until the next mint. |

The accounts of an application are the ones its chart declares, usually through `users` in the application's values.
A `Credential` appears when a user is added to the application and goes away when the user is removed.
Tenants cannot create, edit or delete a `Credential` directly.

### Account Secret and stored formats

Behind each `Credential`, the platform keeps an account Secret in the tenant namespace, named `<credential>.account`.
The application's operator reads the password from that Secret and applies it to the engine.
No tenant role can read account Secrets, and they are not listed through `tenantsecrets`.

The Secret holds the password in the stored format the application kind needs:

| Format | Stored value |
|---|---|
| `scram-sha-256` | A PostgreSQL SCRAM-SHA-256 verifier. |
| `mysql-native` | A MySQL `mysql_native_password` hash. |
| `sha256` | A hex SHA-256 digest. |
| `plaintext` | The password itself, for engines that check against the plaintext. The Secret is still unreadable to tenants. |

Each kind uses the format its engine accepts; [Application passwords]({{% ref "/docs/next/applications/passwords" %}}) lists them.

A minted password is 32 characters long, drawn from upper- and lowercase letters and digits.

## Who can do what

The `Credential` resource and its subresources are granted through the tenant roles described in [Users and roles]({{% ref "/docs/next/operations/oidc/users_and_roles" %}}):

| Tenant role | List and read `Credential` | Mint and revoke |
|---|---|---|
| `view` | yes | no |
| `use` | yes | no |
| `admin` | yes | yes |
| `super-admin` | yes | yes |

The tenant ServiceAccount, which the dashboard signs in with when OIDC is off, can also mint and revoke.

A `Credential` never shows a password, so the read verbs are safe to grant to every role.
A user without the mint verb can see who changed a password and when, and asks an administrator for a new one.

## Using the API with kubectl

Use the full resource name `credentials.core.cozystack.io`, since other API groups may also serve a resource named `credentials`.

### List accounts

```bash
kubectl -n tenant-acme get credentials.core.cozystack.io
```

```console
NAME                  APPLICATION       USER   ORIGIN      AGE
postgres-orders.app   Postgres/orders   app    Minted      14d
postgres-orders.web   Postgres/orders   web    NotIssued   3m
```

### Mint a password

A mint is a `create` on the `mint` subresource, with a `CredentialRequest` as its body.
`kubectl` has no verb for it, so send the request with `kubectl create --raw`:

```bash
kubectl create --raw "/apis/core.cozystack.io/v1alpha1/namespaces/tenant-acme/credentials/postgres-orders.web/mint" \
  -f <(echo '{"apiVersion":"core.cozystack.io/v1alpha1","kind":"CredentialRequest"}')
```

The answer carries the account name and the new password:

```json
{
  "apiVersion": "core.cozystack.io/v1alpha1",
  "kind": "CredentialRequest",
  "status": {
    "username": "web",
    "password": "q7Lr0cXbV2mN9sKd4TfWzA8hPj3YeG1u",
    "issuedAt": "2026-12-02T09:14:07Z"
  }
}
```

This is the only time the password is shown. Store it where the client reads it from, for example with `jq -r .status.password`, before you close the terminal.
For an account whose engine issues a key pair rather than a password, the answer also carries `accessKeyID`.

Every mint replaces the previous password.
The API returns as soon as the new password is stored; the application's operator applies it to the engine within seconds, and from then on the previous password is rejected.
Connections that are already open are not closed.
A client that logs in right after the mint may be refused for those few seconds, so retry the first login rather than minting again.

### Revoke a password

A revoke is a `create` on the `revoke` subresource with the same body:

```bash
kubectl create --raw "/apis/core.cozystack.io/v1alpha1/namespaces/tenant-acme/credentials/postgres-orders.web/revoke" \
  -f <(echo '{"apiVersion":"core.cozystack.io/v1alpha1","kind":"CredentialRequest"}')
```

The answer carries `username` and `issuedAt` and no password.
Once the engine applies the change, nobody can log in as the account until the next mint.

### Concurrent mints

Two administrators who mint the same account one after the other each receive a password, and only the second one works.
To avoid replacing a password somebody else has just received, send the `Credential`'s `resourceVersion` as a precondition:

```bash
rv=$(kubectl -n tenant-acme get credentials.core.cozystack.io postgres-orders.web -o jsonpath='{.metadata.resourceVersion}')
kubectl create --raw "/apis/core.cozystack.io/v1alpha1/namespaces/tenant-acme/credentials/postgres-orders.web/mint" \
  -f <(echo '{"apiVersion":"core.cozystack.io/v1alpha1","kind":"CredentialRequest","spec":{"preconditions":{"resourceVersion":"'"$rv"'"}}}')
```

If the account changed since it was read, the request fails with `409 Conflict`, the message names who changed it, and no password is issued.
Read the `Credential` again and decide whether to mint.

A request with `dryRun=All` checks permissions and preconditions and returns no password.

### Errors

| Response | Cause |
|---|---|
| `403 Forbidden` | The caller holds no `create` on `credentials/mint` or `credentials/revoke` in the namespace. |
| `404 Not Found` | No such account, or the application's release is gone. |
| `409 Conflict`, "changed" | The precondition no longer matches. Read the `Credential` again. |
| `409 Conflict`, "being seeded" or "changed while the request was in flight" | The platform is creating the account or another operation landed at the same moment. Retry. |
| `409 Conflict`, "has a Secret it did not create" | A Secret that the platform did not create already exists under the account Secret's name. A platform administrator has to remove it before the account can be used. |

## Dashboard

The page of an application that has accounts shows a **Credentials** tab.
It lists each account with its origin and history.

A user who may mint sees a **Generate password** button for each account, and a **Revoke** button for an account that has a working password.
The dashboard shows a generated password once, in a dialog with a **Copy password** button, and does not store it; closing the dialog discards it.
A user with read access only sees the list without the buttons.

## Rotation and idempotency

There is no scheduled rotation. Rotate a password by minting again, at whatever interval your policy needs.

A mint is not idempotent: each call issues a new password and invalidates the previous one.
If the response of a mint is lost, mint again; the password from the lost response no longer matters, because the new mint replaced it.
A revoke can be repeated safely.

## Audit

Every mint and revoke is recorded in three places:

- the `Credential`'s `status.password` and `status.history`, which tenants can read;
- an Event on the application, with reason `CredentialIssued` or `CredentialRevoked`, naming the account and the caller;
- the kube-apiserver audit log, if the cluster collects it, as a `create` on the `credentials/mint` or `credentials/revoke` subresource.

None of them carries the password.
The caller recorded in `by` is a person only when users sign in through [OIDC]({{% ref "/docs/next/operations/oidc" %}}); without OIDC it is usually the tenant ServiceAccount.

## Deleting an application

Deleting an application removes its accounts and their account Secrets.
Deleting an application whose release is suspended is refused, because Flux skips the uninstall of a suspended release and would leave the database running after its account Secrets are gone.
Resume the release first.
