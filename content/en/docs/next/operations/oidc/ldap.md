---
title: "Connecting Active Directory or LDAP"
linkTitle: "Active Directory and LDAP"
description: "Federate users and groups from Active Directory or another LDAP directory into the platform Keycloak and map them onto tenant access levels."
weight: 55
---

This guide connects an existing Active Directory (AD) or LDAP directory to the Keycloak that Cozystack deploys, so that directory users sign in to the dashboard and to `kubectl` with their own accounts, and directory groups decide which tenants they can reach and at which access level.

The directory stays the source of truth for users, passwords and group membership. Keycloak reads them through its User Federation (LDAP) provider, and Cozystack does not need to know anything about the directory beyond what Keycloak passes on in the token.

## How access is wired

When OIDC is enabled (`authentication.oidc.enabled: true` in the Platform Package), Cozystack configures Keycloak and Kubernetes RBAC as follows:

- The realm is named after `authentication.oidc.realmName`, which defaults to `cozy`. This guide uses `cozy`; substitute your value if you changed it.
- Every tenant gets four Keycloak groups in that realm: `<tenant>-view`, `<tenant>-use`, `<tenant>-admin` and `<tenant>-super-admin`. `<tenant>` is the tenant namespace: `tenant-root` for the root tenant, `tenant-foo` for a tenant `foo` created in `tenant-root`, and `tenant-foo-bar` for a tenant `bar` created inside `tenant-foo`.
- The realm also has a `cozystack-cluster-admin` group, bound to the `cozystack-cluster-admin` ClusterRole.
- The realm's default `groups` client scope adds a `groups` claim with the user's group names, without the group path, to the tokens it issues, and the tenant RoleBindings name these groups as subjects.

A group grants its access level in its own tenant and in every tenant nested below it. For example, a member of `tenant-foo-admin` is also an admin in `tenant-foo-bar`, and members of `tenant-root-*` groups get that level in every tenant. The permissions of each level are listed in [Users and roles]({{% ref "/docs/next/operations/oidc/users_and_roles" %}}).

So the task is to make a directory user a member of the right Keycloak group. The approach in this guide is to keep groups with exactly these names in the directory and let Keycloak's group mapper link them to the groups Cozystack created:

| Directory group | Effect |
| --- | --- |
| `tenant-foo-view` | Read-only access to tenant `foo` and its nested tenants |
| `tenant-foo-admin` | Admin access to tenant `foo` and its nested tenants |
| `cozystack-cluster-admin` | Cluster administrator |

Only the groups you create in the directory are used. A tenant that has no matching directory group is simply not reachable by directory users, and you can still add individual users to its groups in Keycloak by hand.

{{% alert color="info" %}}
Keycloak groups for a tenant are created only while OIDC is enabled. Create the tenant first, check that its groups appear under **Groups** in the `cozy` realm, and only then add the matching groups to the directory.
{{% /alert %}}

## Prerequisites

- OIDC is enabled and working, as described in [Enable OIDC Server]({{% ref "/docs/next/operations/oidc/enable_oidc" %}}).
- The Keycloak pods can reach the directory over the network on the LDAP or LDAPS port.
- A service account in the directory that can read users and groups (a bind DN and its password).
- For LDAPS or StartTLS with a certificate from a private CA: the CA certificate in PEM format.

To open the Keycloak admin console, use the credentials from the `keycloak-credentials` Secret in `cozy-keycloak`:

```bash
kubectl get secret keycloak-credentials -n cozy-keycloak -o yaml
```

Keycloak is served at `keycloak.<publishing.host>` unless `authentication.oidc.keycloakHost` is set.

## Trust a private CA for LDAPS

Skip this step if the directory serves a certificate from a publicly trusted CA, or if you connect over plain LDAP.

Keycloak initiates the TLS connection to the directory, so it is Keycloak, not the ingress, that has to trust the directory's CA. Cozystack forwards a list of CA certificates to the Keycloak server through the `authentication.oidc.keycloakTruststores` value of the Platform Package. Each entry names one key of an existing Secret or ConfigMap in the `cozy-keycloak` namespace.

1. Store the CA certificate in `cozy-keycloak`. A ConfigMap is enough, since a CA certificate is public:

   ```bash
   kubectl create configmap directory-ca \
     --namespace=cozy-keycloak \
     --from-file=ca.crt=directory-ca.pem
   ```

2. Reference it from the Platform Package:

   ```yaml
   apiVersion: cozystack.io/v1alpha1
   kind: Package
   metadata:
     name: cozystack.cozystack-platform
   spec:
     components:
       platform:
         values:
           authentication:
             oidc:
               enabled: true
               keycloakTruststores:
                 - configMapName: directory-ca
                   key: ca.crt
   ```

   Each entry sets exactly one of `configMapName` or `secretName`. `key` defaults to `ca.crt` and can be omitted. The file may be a PEM bundle or an unencrypted PKCS12 file (`.p12`, `.pfx`, `.pkcs12`); supply only public certificates, never a private key.

3. Wait for the `keycloak` StatefulSet in `cozy-keycloak` to roll out. The certificates are mounted read-only under `/opt/keycloak/conf/truststores`, and Keycloak loads them at startup next to its default Java CAs.

Keep in mind:

- The referenced object and key must exist before the change is applied. A missing object or key keeps the Keycloak pods from starting.
- The trust applies to the whole Keycloak server and all its realms, including connections to external identity providers and SMTP. Restrict write access to the referenced objects to platform administrators.
- Keycloak reads the files only at startup. After replacing the certificate in the same object, restart both Keycloak pods, for example with `kubectl rollout restart statefulset keycloak -n cozy-keycloak`. Alternatively, put the new certificate in an object with a new name and update the reference, which rolls Keycloak out by itself.
- The value is ignored while `authentication.oidc.enabled` is `false`.

Hostname verification is not disabled: the directory's certificate must still name the host used in the connection URL.

## Add the LDAP provider

In the Keycloak admin console, switch to the `cozy` realm and open **User federation**, then add an **LDAP** provider. The fields below are the ones that matter for Active Directory; leave the rest at their defaults unless your directory needs otherwise.

| Field | Value for Active Directory |
| --- | --- |
| Vendor | `Active Directory` (fills in the attribute defaults) |
| Connection URL | `ldaps://dc1.corp.example.com:636`, or `ldap://...:389` together with **Enable StartTLS** |
| Use Truststore SPI | On, so that the certificates from the previous section are used |
| Bind type | `simple` |
| Bind DN | The service account, e.g. `CN=svc-keycloak,OU=Service Accounts,DC=corp,DC=example,DC=com` |
| Bind credentials | The service account password |
| Edit mode | `READ_ONLY` |
| Users DN | The subtree that holds the users, e.g. `OU=Staff,DC=corp,DC=example,DC=com` |
| Username LDAP attribute | `sAMAccountName` if users sign in with their Windows logon name, `userPrincipalName` for `user@domain` |

Use **Test connection** and **Test authentication** before saving. A certificate error on the first test means the CA is not in the Keycloak truststore yet or the certificate does not match the host in the connection URL.

With `READ_ONLY`, passwords are checked against the directory and cannot be changed from Keycloak, which keeps the directory the single place where accounts are managed.

## Map directory groups onto tenant groups

Open the provider you created, go to its **Mappers** tab and add a mapper of type `group-ldap-mapper`:

| Field | Value |
| --- | --- |
| LDAP Groups DN | The subtree that holds the Cozystack groups, e.g. `OU=Cozystack,OU=Groups,DC=corp,DC=example,DC=com` |
| Group Name LDAP Attribute | `cn` |
| Group Object Classes | `group` |
| Membership LDAP Attribute | `member` |
| Membership Attribute Type | `DN` |
| LDAP Filter | Optional, e.g. `(\|(cn=tenant-*)(cn=cozystack-cluster-admin))` to import only these groups |
| Mode | `READ_ONLY` |
| User Groups Retrieve Strategy | `GET_GROUPS_FROM_USER_MEMBEROF_ATTRIBUTE` for Active Directory |
| Groups Path | `/`, so that the groups land at the top level where Cozystack created them |
| Drop non-existing groups during sync | Off |

Save the mapper and use **Sync LDAP groups to Keycloak**. A directory group whose name equals an existing top-level Keycloak group, such as `tenant-foo-admin`, is linked to that group; a group with no such counterpart is created in Keycloak and has no effect on access.

{{% alert color="warning" %}}
Keep **Drop non-existing groups during sync** off. With the groups path set to `/`, turning it on deletes every top-level Keycloak group that is not in the directory, including the groups of tenants that have no directory counterpart and `cozystack-cluster-admin`.
{{% /alert %}}

Keycloak's own documentation describes the remaining provider and mapper settings: see [LDAP and Active Directory](https://www.keycloak.org/docs/latest/server_admin/#_ldap) in the Keycloak Server Administration Guide.

## Verify

1. Sign in to the dashboard as a directory user who is a member of, for example, `tenant-foo-view`. The user should see tenant `foo` and nothing outside it.
2. In Keycloak, open the user under **Users** and check the **Groups** tab: the directory groups should be listed.
3. With a kubeconfig that uses OIDC, check the identity Kubernetes sees:

   ```bash
   kubectl auth whoami
   ```

   The `Groups` field must contain `tenant-foo-view`. If it does not, the token carries no such group: recheck the mapper settings and the user's group membership in the directory.

Tokens carry the groups the user had when they were issued. After changing a user's directory groups, have the user sign out and sign in again so that a new token is issued.
