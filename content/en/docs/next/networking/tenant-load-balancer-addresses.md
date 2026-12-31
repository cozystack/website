---
title: "LoadBalancer addresses from a tenant's own subnet"
linkTitle: "Tenant LoadBalancer addresses"
description: "Give a tenant LoadBalancer addresses from a subnet of its own: a MetalLB pool restricted to the tenant's namespaces, or reserved addresses with IPAddressClaim and EndpointAttachment."
weight: 28
---

By default every `LoadBalancer` Service in the cluster draws from the same MetalLB pools, so tenants share one range of external addresses. This page shows how to give a tenant addresses from a subnet that belongs to it alone, for example a block the tenant brought along or a range routed to its network.

There are two ways to do it, and they can be combined:

| | Dedicated MetalLB pool | Reserved addresses |
| --- | --- | --- |
| Packages | MetalLB only (part of the platform) | `cozystack.address-controller` and `cozystack.metallb-iad`, optional |
| Who picks the address | MetalLB, automatically | The tenant, through an `IPAddressClaim` |
| Address survives deleting the Service | No | Yes, it belongs to the claim |
| Address for a managed application | Whatever its `LoadBalancer` Service gets | Attached with an `EndpointAttachment` |

Both rely on the same tenant namespace layout. A tenant `foo` created in the root tenant lives in the namespace `tenant-foo`, and a tenant `bar` created inside it lives in `tenant-foo-bar`. Every tenant namespace carries a label for itself and for each of its ancestors: `tenant-foo-bar` has `tenant.cozystack.io/tenant-root: ""`, `tenant.cozystack.io/tenant-foo: ""` and `tenant.cozystack.io/tenant-foo-bar: ""`. Selecting on `tenant.cozystack.io/tenant-foo` therefore matches the tenant and everything nested in it.

## Option 1: a MetalLB pool restricted to the tenant

MetalLB's `IPAddressPool` has a `serviceAllocation` section that limits which Services may take addresses from the pool. Restricted to the tenant's namespaces, the pool serves that tenant and nobody else.

The administrator creates the pool and its advertisement in `cozy-metallb`, next to the platform's own pool:

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: tenant-foo
  namespace: cozy-metallb
spec:
  addresses:
    - 198.51.100.0/27
  autoAssign: true
  serviceAllocation:
    priority: 10
    namespaceSelectors:
      - matchLabels:
          tenant.cozystack.io/tenant-foo: ""
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: tenant-foo
  namespace: cozy-metallb
spec:
  ipAddressPools:
    - tenant-foo
```

- `namespaceSelectors` matches `tenant-foo` and its nested tenants. To cover only the listed namespaces instead, use `namespaces: [tenant-foo]`.
- `priority` makes MetalLB prefer this pool for matching Services. A pool with no priority is used only when the pools with a priority cannot serve the Service, and among several matching pools the lowest value wins.
- Use a `BGPAdvertisement` instead of the `L2Advertisement` if the subnet is announced over BGP. How the range reaches the nodes is MetalLB configuration and is up to the administrator.

`LoadBalancer` Services in the tenant's namespaces then get addresses from `198.51.100.0/27`: those of managed applications with `external: true`, the tenant's own ingress or gateway, and the Services that the cloud provider of a tenant Kubernetes cluster creates for `LoadBalancer` Services inside that cluster. Services in other namespaces never get an address from this pool.

### Keep the tenant off the shared pool

The restriction works in one direction: other tenants cannot use the dedicated pool, but the tenant can still use any pool without `serviceAllocation`. When the dedicated pool runs out, its Services fall back to the shared pool.

To prevent that, restrict the shared pool to everything except the tenant:

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: cozystack
  namespace: cozy-metallb
spec:
  addresses:
    - 192.168.100.200-192.168.100.250
  autoAssign: true
  serviceAllocation:
    namespaceSelectors:
      - matchExpressions:
          - key: tenant.cozystack.io/tenant-foo
            operator: DoesNotExist
```

A Service of the tenant then stays `Pending` without an address once the dedicated pool is exhausted, instead of taking a shared one. Before restricting a pool that is already in use, list the tenant's Services that hold an address from it (`kubectl get svc -n tenant-foo`): those addresses no longer match the pool's rules, so plan to move the Services to the dedicated pool.

## Option 2: reserved addresses from the tenant's subnet

With the optional address packages, an address becomes an object of its own: the tenant reserves it with an `IPAddressClaim`, it stays reserved when the Service using it is deleted, and it can be moved from one application to another. The packages, the admission policy that comes with them and their lifecycle are described in [Reserved IP addresses]({{% ref "/docs/next/networking/reserved-ip-addresses" %}}); this section shows how to point them at a tenant's own subnet.

### Give the tenant a class

The administrator creates a pool with `autoAssign: false`, so that MetalLB never hands its addresses out on its own, and an `IPAddressClass` that names it:

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: tenant-foo-reserved
  namespace: cozy-metallb
spec:
  addresses:
    - 198.51.100.32/27
  autoAssign: false
  serviceAllocation:
    namespaces:
      - cozy-metallb-iad
    namespaceSelectors:
      - matchLabels:
          tenant.cozystack.io/tenant-foo: ""
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: tenant-foo-reserved
  namespace: cozy-metallb
spec:
  ipAddressPools:
    - tenant-foo-reserved
---
apiVersion: local.sdn.cozystack.io/v1alpha1
kind: IPAddressClass
metadata:
  name: tenant-foo
spec:
  provisioner: metallb.drivers.local.sdn.cozystack.io
  reclaimPolicy: Retain
  parameters:
    pool: tenant-foo-reserved
```

The `serviceAllocation` block is optional. If you set it, it must admit `cozy-metallb-iad`, where the driver holds reserved addresses on placeholder Services, as well as the tenant's namespaces; the driver does not check this.

{{% alert color="info" %}}
An `IPAddressClass` is cluster-scoped and is not limited to one tenant, in the same way a StorageClass is not: any tenant that can create claims can claim from any class. The `serviceAllocation` restriction above keeps other tenants from using the addresses on their Services, but not from reserving them. Do not mark a tenant's class as the default class.
{{% /alert %}}

### Reserve an address

A tenant admin creates a claim in the tenant namespace and reads the address from its status:

```yaml
apiVersion: local.sdn.cozystack.io/v1alpha1
kind: IPAddressClaim
metadata:
  name: db-public
  namespace: tenant-foo
spec:
  className: tenant-foo
```

```bash
kubectl -n tenant-foo get ipaddressclaim db-public -o jsonpath='{.status.addresses[*].address}'
```

### Attach it to a managed application

An `EndpointAttachment` publishes one tenant-facing Service of a managed application on a dedicated address. The controller creates an additional `LoadBalancer` Service that mirrors the endpoint's selector and ports and carries the claim; the application's own Service is not changed.

For example, to expose the read-write endpoint of a `Postgres` named `db` on the reserved address:

```yaml
apiVersion: local.sdn.cozystack.io/v1alpha1
kind: EndpointAttachment
metadata:
  name: db-rw
  namespace: tenant-foo
spec:
  applicationRef:
    kind: Postgres
    name: db
  endpoint:
    serviceName: postgres-db-rw
  loadBalancer:
    claimName: db-public
```

The fields:

- `applicationRef` names the application in the same namespace. `group` defaults to `apps.cozystack.io`.
- `endpoint.serviceName` is one of the application's tenant-facing Services. A Service of another application, or one that is not marked as tenant-facing, is refused.
- `loadBalancer` selects the address with exactly one of:
  - `claimName`: an existing claim in the namespace. The claim outlives the attachment, so deleting the attachment keeps the address reserved.
  - `className`: a class to create a new claim from. The claim is owned by the attachment and is deleted with it.

  With neither, a claim is created from the default class.
- `loadBalancer.family` (`IPv4`, `IPv6` or `Dual`) is passed to a created claim and checked against a referenced one. `loadBalancer.ports` publishes only a subset of the endpoint's ports.
- `loadBalancer.method` (`WholeIP` or `PortList`) and `allowICMP` apply to virtual machine endpoints only.

`applicationRef`, `className`, `claimName` and `family` cannot be changed after creation, since changing them could release an address a client has already allow-listed. To move an address to another application, delete the attachment and create a new one that names the same claim.

Check the result:

```bash
kubectl -n tenant-foo get endpointattachment db-rw
kubectl -n tenant-foo get endpointattachment db-rw -o jsonpath='{.status.addresses}'
```

`status.phase` is `Attached` once the address and the Service are wired, and `status.serviceName` names the Service that was created. Otherwise the `Resolved` and `Provisioned` conditions give the reason, for example:

- `ClaimPending`: the claim is not bound yet, or the address packages are not installed.
- `ClassNotAccepted`: the MetalLB driver has not accepted the claim's class yet. A class whose pool the driver refuses, because it is missing, assigns addresses automatically or is named by another class, also carries a `PoolRefused` event.
- `ClaimInUse`: the claim's address is already attached to another Service.
- `EndpointLineageMismatch` or `EndpointNotTenantFacing`: `endpoint.serviceName` does not belong to the application, or is not a tenant-facing Service.

When the application's endpoint Service disappears, the attachment withdraws its Service, keeps the claim and reports `Detached`; it attaches again when the endpoint returns. Tenant admins and above can create, change and delete `EndpointAttachment` objects, and every access level can read them.

### Attach it from a tenant Kubernetes cluster

Inside a tenant Kubernetes cluster, set the annotation `local.sdn.cozystack.io/ip-address-claim: <claim>` on a `LoadBalancer` Service. The cluster's cloud provider copies it to the Service it creates in the tenant namespace, and the address of the named claim is attached there. See [Reserving and attaching an address]({{% ref "/docs/next/networking/reserved-ip-addresses#reserving-and-attaching-an-address" %}}).
