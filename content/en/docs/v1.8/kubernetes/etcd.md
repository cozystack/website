---
title: "etcd of a Tenant Kubernetes Cluster"
linkTitle: "Control-plane etcd"
description: "Each tenant Kubernetes cluster keeps its control-plane state in an etcd of its own. Learn what it creates, how to size it, and what happens to clusters created before Cozystack v1.8."
weight: 42
---

The control plane of a [tenant Kubernetes cluster]({{% ref "/docs/v1.8/kubernetes" %}}) keeps its state, every object of the cluster's Kubernetes API, in etcd.
Starting with Cozystack v1.8, each tenant Kubernetes cluster runs its own etcd.
The etcd is created with the cluster and deleted with it.

Before v1.8, a cluster kept its state in the shared `etcd` service of the nearest tenant above it that had `etcd: true`.
All clusters below that tenant shared one etcd, one certificate authority and one set of volumes, separated only by a key prefix.
A cluster could not start until an administrator had turned on `etcd` for one of its tenants, and tenant users usually cannot do that themselves.

With an etcd per cluster:

-   A cluster starts in any tenant. No tenant needs `etcd: true` for it.
-   The load, failure or loss of one cluster's etcd does not touch any other cluster.
-   The etcd runs in the cluster's own namespace and counts against that tenant's quota.

Clusters that existed before the upgrade to v1.8 stay on the shared etcd they already use.
See [Clusters created before Cozystack v1.8](#clusters-created-before-cozystack-v18).

## What a cluster gets

For a `Kubernetes` application named `<name>` in the tenant namespace `<namespace>`, Cozystack creates:

| Object | Name |
| --- | --- |
| `EtcdCluster`, managed by the Cozystack [etcd-operator](https://github.com/cozystack/etcd-operator) | `kubernetes-<name>-etcd` |
| Member pods and their volumes | `kubernetes-<name>-etcd-<random suffix>`, volume `data-<member pod name>` |
| Headless Service, the endpoint of the `DataStore` the control plane uses | `kubernetes-<name>-etcd` |
| Client Service | `kubernetes-<name>-etcd-client` |
| TLS Secrets, issued by cert-manager | `kubernetes-<name>-etcd-ca-tls`, `-client-tls`, `-server-tls`, `-peer-tls`, `-peer-ca-tls` |
| Kamaji `DataStore`, cluster-scoped | `<namespace>.kubernetes-<name>`, shortened with a hash past 63 characters |
| Defragmentation `CronJob` | `kubernetes-<name>-etcd-defrag`, shortened with a hash past 52 characters |

To see them, run the following against the management cluster:

```bash
kubectl -n <namespace> get etcdclusters.etcd-operator.cozystack.io kubernetes-<name>-etcd
kubectl -n <namespace> get pods,pvc -l etcd-operator.cozystack.io/cluster=kubernetes-<name>-etcd
```

The `Available` condition of the `EtcdCluster` tells whether the etcd has quorum.
The control plane names the `DataStore` it runs on in its `KamajiControlPlane`:

```bash
kubectl -n <namespace> get kamajicontrolplanes.controlplane.cluster.x-k8s.io kubernetes-<name> \
  -o jsonpath='{.spec.dataStoreName}{"\n"}'
```

## Number of members and resources

The `etcd.replicas` field of the `Kubernetes` application sets the number of etcd members.
It accepts only `3` and `1`:

-   `3`, the default, keeps the cluster working through the loss of one member.
    The members are spread over different nodes.
-   `1` runs a single member with no failover.
    While its node or volume is down, the control plane of the cluster is down too.
    Use it for test and development clusters, or where the tenant quota cannot fit three members.

```yaml
apiVersion: apps.cozystack.io/v1alpha1
kind: Kubernetes
metadata:
  name: dev
  namespace: tenant-team1
spec:
  etcd:
    replicas: 1
```

Each member starts with limits of 1000m CPU and 512Mi memory and a 4Gi volume, all counted against the tenant's resource quota.
A three-member etcd therefore takes 3 CPU and 1.5Gi memory of limits and 12Gi of storage before the cluster runs anything.
These values are not configurable.
Where a VerticalPodAutoscaler runs, it sets each member's requests when the member pod is recreated, up to 5000m CPU and 8Gi memory divided by the platform's CPU and memory allocation ratios (500m and 8Gi at the default ratios of 10 and 1), and scales the limits in proportion.
A recreated member can therefore need more quota than the first one did.

If the tenant quota cannot fit the members, they do not start, and neither does the cluster's control plane.
Check the tenant's quota before creating a cluster.

## Storage

The platform administrator chooses the StorageClass of the etcd volumes in the [Platform Package]({{% ref "/docs/v1.8/operations/configuration/platform-package#kubernetes-etcd" %}}), one for each shape:

-   `kubernetesEtcd.storageClassLocal` for three members.
    The members already replicate the data between themselves, so a node-local class avoids storing every write twice more.
-   `kubernetesEtcd.storageClassReplicated` for one member.
    A single member has nothing but its volume, so a replicated class lets its data outlive the node.

When a value is empty, the etcd uses the default StorageClass of the tenant namespace.
The StorageClass is fixed when the etcd is created: changing the platform values later affects only etcds created afterwards.

Changing `etcd.replicas` on a running cluster keeps the StorageClass the etcd started with:

-   From 1 to 3 is always allowed. The new members use the class of the first one.
-   From 3 to 1 is refused when the etcd is on the class named by `kubernetesEtcd.storageClassLocal`, or when `kubernetesEtcd.storageClassReplicated` is set and the etcd is on any other class.
    A single member on such a volume would hold the only copy of the control-plane state on storage that does not replicate it.
    The application then reports a failed reconcile with a message saying so; set `etcd.replicas` back to `3` to clear it.

## Network access

Where Cilium network policies are available, a policy named `kubernetes-<name>-etcd` closes the etcd's client and peer ports, 2379 and 2380, to everyone except:

-   the etcd's own members;
-   pods in the same namespace labelled `policy.cozystack.io/allow-to-etcd-cluster: kubernetes-<name>-etcd`, which the cluster's control plane, the defragmentation Job and the backup Job carry;
-   pods in `kube-system` and in platform namespaces labelled `cozystack.io/system: "true"`, where Kamaji and the etcd-operator run.

Other pods in the tenant, pods in other tenants and sources outside the management cluster, such as Proxmox workers, are refused.
The `policy.cozystack.io/allow-to-etcd: "true"` label opens only the tenant's shared `etcd` service, not a cluster's etcd.
The metrics port, 2381, stays open.
The etcd also requires a client certificate signed by its own CA.

## Monitoring and maintenance

-   A `WorkloadMonitor` named `kubernetes-<name>-etcd` reports the etcd as operational while a majority of its members is ready.
-   Where the VictoriaMetrics operator is installed, a `VMPodScrape` named `kubernetes-<name>-etcd-pod-scrape` collects the members' metrics.
-   The `kubernetes-<name>-etcd-defrag` CronJob defragments the members, as it does for the tenant `etcd` service.
-   The `Kubernetes` application ships no alert rules for its etcd.
    The alert rules of the tenant [`etcd` service]({{% ref "/docs/v1.8/operations/services/etcd" %}}) come with that service and do not cover a cluster's etcd.

To move a member off a node, see [How to relocate etcd replicas]({{% ref "/docs/v1.8/kubernetes/relocate-etcd" %}}).

## Backups

The `cozy-default` BackupClass routes `Kubernetes` applications to the `Kubernetes` backup strategy.
That strategy reads the `DataStore` from the cluster's control plane and dumps the cluster's keys from it, whether it is the cluster's own etcd or a shared one.
A restore writes the dump back into whatever etcd the control plane runs on at that time.

The `Etcd` backup strategy covers only an `Etcd` application, such as a tenant's shared `etcd` service.
It does not take snapshots of a cluster's own etcd.
Before v1.8, backing up the tenant etcd covered every cluster on it; a cluster with its own etcd needs a backup of its own, through the `Kubernetes` strategy.

## Deleting a cluster

Deleting the `Kubernetes` application deletes its etcd: the `EtcdCluster`, the member volumes, the TLS Secrets and the `DataStore`.
The control-plane state of the cluster is gone afterwards, so take a backup first if you need one.

Deletion finishes even if the etcd never became available, for example because the tenant quota did not fit it.
A cluster on a shared etcd is deleted as before: Kamaji removes the cluster's keys from the shared etcd, and the shared etcd keeps running.

## Clusters created before Cozystack v1.8

The upgrade does not move any cluster to a new etcd.
Whether a cluster gets its own etcd is decided by the `DataStore` its running control plane already names, not by the tenant's `etcd` setting:

-   **A cluster on a shared etcd keeps it.**
    The upgrade creates no etcd for it and restarts none of its control-plane pods.
    Its `etcd` section has no effect.
-   **Changing `etcd` on a tenant no longer moves clusters.**
    Before v1.8, turning on `etcd` for a tenant moved the clusters below it to that tenant's new etcd.
    Now existing clusters stay on their `DataStore`, and new clusters get their own etcd whatever the tenant's setting.
-   **A cluster that never started stays down.** Before v1.8, a cluster created while no tenant above it had `etcd: true` still got a control plane naming the `DataStore` `tenant-root`, which did not exist. It keeps that `DataStore` after the upgrade and still does not start, and migration 63 lists it with no endpoints. Delete it and create it again: it holds no state, and the new cluster gets its own etcd.

### Find the clusters on a shared etcd

On variants that run platform migrations, migration 63 lists, in the log of the migration hook, every cluster that stays on a shared `DataStore`, one line per cluster starting with `shared-etcd:`.
The migration changes nothing.
The [`default`]({{% ref "/docs/v1.8/operations/configuration/variants#default" %}}) variant runs no migrations.

On any variant, list the `DataStore` of every cluster:

```bash
kubectl get kamajicontrolplanes.controlplane.cluster.x-k8s.io -A \
  -o custom-columns='NAMESPACE:.metadata.namespace,CLUSTER:.metadata.name,DATASTORE:.spec.dataStoreName'
```

A `DataStore` named `<namespace>.kubernetes-<name>` is the cluster's own etcd.
A `DataStore` named after a tenant namespace, such as `tenant-root`, is that tenant's shared `etcd` service, if it exists: a `DataStore` that `kubectl get datastores.kamaji.clastix.io` does not list belongs to a cluster that never started.

### Keep the shared etcd while clusters use it

{{% alert color="warning" %}}
Do not turn off `etcd` on a tenant, or delete its `etcd` application, while any cluster still runs on that tenant's `DataStore`.
Removing the service deletes the etcd and its volumes, and with them the control-plane state of every cluster on it.
{{% /alert %}}

A tenant's shared `etcd` service can be turned off once no cluster lists its `DataStore`.

### Moving a cluster to its own etcd

Cozystack v1.8 has no supported way to move an existing cluster from a shared etcd to its own.
Such a move is a Kamaji datastore migration: it blocks writes to the cluster's Kubernetes API while the data is copied, and afterwards every worker's kubelet has to be restarted before it starts new pods.
To give a workload a cluster with its own etcd, create a new cluster and move the workload to it.

Features that need the cluster's own etcd, such as running the cluster inside a cozyplane VPC with the `network` field, are not available to a cluster on a shared etcd.
