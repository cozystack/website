---
title: How to relocate etcd replicas in tenant clusters
linkTitle: How to relocate etcd replicas
description: "Learn how to move a member of the etcd that stores a tenant Kubernetes cluster's state off a node."
weight: 100
---

Tenant Kubernetes clusters do not use the etcd of the management cluster.
Each cluster created on Cozystack v1.8 or later runs its own etcd, `kubernetes-<name>-etcd`, in its tenant namespace.
A cluster created before v1.8 may still use the shared `etcd` service of a tenant above it, which is named `etcd`.
See [etcd of a tenant Kubernetes cluster]({{% ref "/docs/v1.8/kubernetes/etcd" %}}) to find out which etcd a cluster uses.

Both kinds of etcd are run by the Cozystack etcd-operator, and a member can be moved off a node the same way in both.
Moving a member is not automated: you remove the member, and the operator adds a new one with an empty volume, which then copies the data from the other members.

{{% alert color="warning" %}}
Do this only for an etcd with three or more members, all of them healthy, and one member at a time.
While the replacement catches up, the etcd cannot lose another member without losing quorum.
On a one-member etcd, removing the member deletes the only copy of the data.
{{% /alert %}}

By default, the scheduler does not put a second member of an etcd on a node while another node has none, and it counts a cordoned node as such a node.
To move a member to another node, the management cluster therefore needs a schedulable node that runs no member of this etcd.
Otherwise the replacement member stays `Pending` until the node you freed is uncordoned.

Set the namespace and the name of the `EtcdCluster`:

```bash
# tenant namespace the etcd runs in
NAMESPACE=tenant-demo
# kubernetes-<name>-etcd for a cluster's own etcd, or etcd for a tenant's shared etcd service
ETCD=kubernetes-demo-etcd
```

1.  Check that every member is ready, and find the member on the node you are freeing:

    ```bash
    kubectl -n "$NAMESPACE" get etcdclusters.etcd-operator.cozystack.io "$ETCD"
    kubectl -n "$NAMESPACE" get pods -o wide -l etcd-operator.cozystack.io/cluster="$ETCD"
    ```

    A member has the same name as its pod.

1.  Cordon the node, so the replacement member is scheduled elsewhere.
    Skip this step if you only want to give the member a fresh volume on the same node.

    ```bash
    kubectl cordon <node>
    ```

1.  Allow the deletion of the member, then delete it.
    The annotation marks the deletion as deliberate, since deleting a member discards its volume. Cozystack does not install the admission policy that enforces it, so a deletion without the annotation is not refused: check the member name before you run the command.

    ```bash
    MEMBER=<member pod name>
    kubectl -n "$NAMESPACE" annotate etcdmembers.etcd-operator.cozystack.io "$MEMBER" \
      etcd-operator.cozystack.io/allow-deletion=true
    kubectl -n "$NAMESPACE" delete etcdmembers.etcd-operator.cozystack.io "$MEMBER"
    ```

    The operator removes the member from the etcd cluster, then deletes its pod and volume.

1.  Wait for the operator to add the replacement member and for the `EtcdCluster` to report all members ready again:

    ```bash
    kubectl -n "$NAMESPACE" get pods -o wide -l etcd-operator.cozystack.io/cluster="$ETCD" --watch
    ```

1.  When the node's maintenance is over, uncordon it:

    ```bash
    kubectl uncordon <node>
    ```

The etcd-operator's [operations guide](https://github.com/cozystack/etcd-operator/blob/main/docs/operations.md) has more on members, scaling and recovery.

To learn more about tenant nesting and shared services, read the [Tenants guide]({{% ref "/docs/v1.8/guides/tenants" %}}).
