---
title: "Migrating from LINSTOR to Blockstor"
linkTitle: "Migrating to Blockstor"
description: "How to move an existing cluster's storage control plane from LINSTOR to Blockstor without recreating volumes"
weight: 7
---

Blockstor is a LINSTOR-API-compatible storage control plane that keeps its state in Kubernetes custom resources. It serves the same CSI driver and the same StorageClasses, so an existing cluster can move across without recreating volumes: the PersistentVolumes, the zvols or LVs behind them and the running DRBD devices all stay where they are. What changes is the control plane that manages them.

{{% alert color="warning" %}}
Blockstor is **experimental**, and this procedure has been run on test clusters only. Read the whole page before starting, rehearse on a cluster you can afford to lose, and run it in a maintenance window.
{{% /alert %}}

This page is the Cozystack side of the procedure. The [Blockstor migration runbook](https://github.com/cozystack/blockstor/blob/v0.4.1/docs/linstor-migration.md) is the full reference: it lists what the converter carries over and what it does not, every pre-flight check, and the rollback cases. Where this page says "the runbook", it means that document.

## How the migration works

No data is copied. `linstor-migrate` converts LINSTOR's database into Blockstor custom resources, and Blockstor then adopts the volumes already on disk, keeping each one's DRBD minor, node ID and TCP port.

Setting `storage.backend: blockstor` on its own does not do this. It would put piraeus-operator into external mode, delete linstor-controller and repoint the CSI driver before a single volume is adopted. A cluster that holds LINSTOR volumes moves through `storage.blockstorMigration` instead, which splits the switch into the order the runbook needs:

| Step | `storage.blockstorMigration` | What runs |
| --- | --- | --- |
| Freeze and convert | not set, backend `linstor` | LINSTOR, with its controller and CSI provisioner scaled to zero |
| Hold | `hold` | Blockstor's apiserver and satellites; its controller stays at zero replicas; CSI still talks to LINSTOR |
| Adopt | `adopt` | The Blockstor controller adopts the volumes; CSI still talks to LINSTOR |
| Finish | removed | piraeus-operator switches to external mode and repoints CSI at Blockstor |

While the value is `hold` or `adopt`, every piraeus object renders exactly as under LINSTOR. piraeus-operator keeps running throughout and has nothing to change.

## Before you start

You need:

- Cozystack v1.8.0 or later. It is the first release with `storage.blockstorMigration`, and it deploys Blockstor v0.4.0 or later, the first Blockstor release that completes this procedure.
- `linstor-migrate` from Blockstor v0.4.1, the current release; the converter and the runbook have not changed since v0.4.0. There is no prebuilt binary, so build it with Go 1.25 or later:

  ```bash
  go install github.com/cozystack/blockstor/cmd/linstor-migrate@v0.4.1
  ```

- The `blockstor` client for your platform from the [v0.4.1 release](https://github.com/cozystack/blockstor/releases/tag/v0.4.1), plus `kubectl` and `jq`. The client reads your kubeconfig. Its encryption commands look for Blockstor's Secrets in `blockstor-system` by default, so set `export BLOCKSTOR_NAMESPACE=cozy-linstor` first.
- A healthy cluster: `linstor r l --faulty` is empty, every diskful replica is `UpToDate` and no node is offline. An Inconsistent or SyncTarget replica stays that way after adoption.
- The LINSTOR master passphrase, if any volume is LUKS-encrypted. Under Cozystack it is `MASTER_PASSPHRASE` in the `linstor-passphrase` Secret in `cozy-linstor`. A cluster whose master passphrase is lost cannot convert its LUKS volumes.
- Free space in the storage pools. After adoption Blockstor's balance pass, like LINSTOR's, adds replicas to any volume that has fewer diskful replicas than its resource group's place count, and each new replica is a full sync. Setting `BalanceResourcesEnabled` to `false` on the definition, its resource group or the controller turns this off.

Run each step that changes the platform Package as its own change, and never together with a Cozystack upgrade. An upgrade can bring a new piraeus-operator or linstor-csi, and the running operator would roll their pods out in the middle of the migration.

Do not delete the LINSTOR custom resources (`*.internal.linstor.linbit.com`) after the migration for as long as you may want to roll back. They are the only complete copy of LINSTOR's database.

## 1. Freeze LINSTOR

Write down the current replica count of the CSI controller, then scale it and the LINSTOR controller to zero, in this order:

```bash
kubectl -n cozy-linstor get deploy linstor-csi-controller -o jsonpath='{.spec.replicas}{"\n"}'
kubectl -n cozy-linstor scale deploy/linstor-csi-controller --replicas=0
kubectl -n cozy-linstor scale deploy/linstor-controller --replicas=0
```

The satellites and the DRBD devices keep serving I/O; only the control plane stops. With the CSI controller down, nothing creates, attaches or deletes volumes until the end of the procedure. Running pods keep their volumes, while new pods that need an attach wait.

Leave piraeus-operator running. The `LinstorCluster` sets no replica count, so the operator keeps both Deployments at the zero you set.

## 2. Dump the LINSTOR database

Dump every LINSTOR table at its CRD's storage version:

```bash
mkdir dump && cd dump
kubectl get crds -o json \
  | jq -r '.items[] | select(.spec.group == "internal.linstor.linbit.com")
           | "\(.metadata.name) \(.spec.names.plural) \(.spec.versions[] | select(.storage) | .name)"' \
  | while read -r crd plural version; do
      kubectl get "$plural.$version.internal.linstor.linbit.com" -o json > "$crd.json" \
        || { echo "failed to dump $crd" >&2; exit 1; }
    done
jq -r '.items[].apiVersion' *.json | sort | uniq -c
cd ..
```

The version has to be named: a plain `kubectl get` reads LINSTOR's tables at an old schema version and silently drops fields, such as each replica's DRBD ports, and `linstor-migrate` refuses such a dump. The last command should print one storage version for every table, plus `internal.linstor.linbit.com/v1` for `linstorversion`.

The dump contains DRBD shared secrets and the LUKS passwords wrapped under LINSTOR's master key. Keep it as carefully as the master passphrase.

## 3. Capture the live DRBD state

Record the port each replica listens on, from the kernel on every satellite. The converter checks LINSTOR's ports against this file and keeps the kernel's port where the two disagree, so adoption does not move a live connection:

```bash
for pod in $(kubectl -n cozy-linstor get pods -l app.kubernetes.io/component=linstor-satellite \
               -o jsonpath='{.items[*].metadata.name}'); do
  node=$(kubectl -n cozy-linstor get pod "$pod" -o jsonpath='{.spec.nodeName}')
  kubectl -n cozy-linstor exec "$pod" -- drbdsetup show | awk -v node="$node" '
    /^resource / { rd = $2; gsub(/"/, "", rd) }
    /_this_host ipv[46]/ && rd != "" { n = split($3, a, ":"); port = a[n]; sub(/;$/, "", port); print rd, node, port; rd = "" }'
done | sort -u > drbd-ports.txt
```

Each line is `<rd> <node> <port>`, so replicas of one definition that listen on different ports keep their own. If your LINSTOR node names differ from the Kubernetes node names, put the LINSTOR name in the second column.

Save the full DRBD configuration of every node too. Blockstor applies the configuration it renders as soon as it adopts a resource, and this copy is what you compare against afterwards:

```bash
for pod in $(kubectl -n cozy-linstor get pods -l app.kubernetes.io/component=linstor-satellite \
               -o jsonpath='{.items[*].metadata.name}'); do
  node=$(kubectl -n cozy-linstor get pod "$pod" -o jsonpath='{.spec.nodeName}')
  kubectl -n cozy-linstor exec "$pod" -- drbdsetup show > "drbd-before-$node.txt"
done
```

A `zfs snapshot -r` of each pool at this point gives a rollback point that does not depend on either control plane. Blockstor does not track or delete these snapshots; remove them yourself once they are no longer needed.

## 4. Convert

If the cluster has LUKS volumes, write the LINSTOR master passphrase to a file on tmpfs, byte for byte:

```bash
kubectl -n cozy-linstor get secret linstor-passphrase -o jsonpath='{.data.MASTER_PASSPHRASE}' | base64 -d > /run/linstor-pass
```

Convert the dump:

```bash
linstor-migrate -in ./dump -drbd-ports ./drbd-ports.txt -out ./blockstor-manifests.yaml \
  -linstor-passphrase-file /run/linstor-pass \
  -keyring-out ./blockstor-keyring.yaml -keyring-namespace cozy-linstor
shred -u /run/linstor-pass
```

The converter decrypts each LUKS password with the LINSTOR passphrase and wraps it again under a new Blockstor master key. `./blockstor-keyring.yaml` is the keyring Secret that holds that key, protected by the same LINSTOR passphrase, so the existing `linstor-passphrase` Secret unlocks Blockstor too. Nothing has to be done on the nodes: no extra key slot and no key read from the kernel. `-keyring-namespace cozy-linstor` matters, because the default is `blockstor-system`.

Without LUKS volumes, drop the last three flags. A dump with LUKS volumes is refused without them, and so is a passphrase given to a cluster that never had one.

Read the report on stderr from start to finish. Every `warning:` line is something the converter refused to guess. In particular, check that every LUKS definition reports its passwords migrated, and resolve every `no DRBD port` line: a replica without a known port gets a fresh one and reconnects on adoption, and a Blockstor replica's port cannot be changed later. The runbook lists everything the converter skips, such as definitions with external DRBD metadata.

Before going on, run the runbook's [pre-flight](https://github.com/cozystack/blockstor/blob/v0.4.1/docs/linstor-migration.md#pre-flight-do-all-of-these-before-touching-anything) name checks against the converted manifests. Blockstor finds each volume on disk by name, and a single-replica volume whose name does not match comes up as a new, empty disk.

Then apply the keyring Secret. It has to be in place before the Blockstor controller starts for the first time: a controller that finds the passphrase Secret and no keyring creates a keyring of its own, and the converted volumes would never open under it.

```bash
kubectl apply -f ./blockstor-keyring.yaml
```

## 5. Hold: deploy Blockstor with its controller stopped

Set the backend and the first migration step in one change:

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge -p '{
  "spec": {
    "components": {
      "platform": {
        "values": {
          "storage": {
            "backend": "blockstor",
            "acknowledgeBackendChange": "blockstor",
            "blockstorMigration": "hold"
          }
        }
      }
    }
  }
}'
kubectl -n cozy-linstor wait hr/linstor --for=condition=Ready --timeout=15m
```

`acknowledgeBackendChange` confirms this exact switch; without it the platform refuses to change the backend of a running cluster. Once the `linstor` HelmRelease is Ready, Blockstor's apiserver and satellites run, the controller Deployment is at 0/0, and nothing of piraeus has changed. The release keeps the controller at zero, so a retried upgrade does not start it.

## 6. Apply the converted manifests

First confirm that the keyring in the cluster is the converted one. The `keyID` in the Secret's `keyring.json` must equal the `luksKey.keyID` in the manifests:

```bash
kubectl -n cozy-linstor get secret blockstor-master-key -o jsonpath='{.data.keyring\.json}' | base64 -d | jq -r '.keyID'
grep -m1 'keyID:' ./blockstor-manifests.yaml
```

`blockstor encryption list-passphrases` cannot tell you this yet: with the controller at zero it prints `encryption: unset`.

Then apply the manifests server-side, in one apply:

```bash
kubectl apply --server-side --field-manager=linstor-migrate -f ./blockstor-manifests.yaml
```

Use server-side apply. `ControllerConfig/default` carries LINSTOR's cluster-wide DRBD options, and after a client-side apply any later server-side apply of that object can take them over and remove them, after which the satellites adjust every resource to the defaults on live connections. Apply all the manifests together, so that every replica of a definition arrives at once.

The controller is still stopped, so the objects have not acted on anything yet.

## 7. Adopt

Start the Blockstor controller:

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge \
  -p '{"spec":{"components":{"platform":{"values":{"storage":{"blockstorMigration":"adopt"}}}}}}'
```

Wait for adoption to converge:

- `blockstor r l --faulty` is empty;
- every diskful replica is `UpToDate`, and none has started an unexpected resync (`out-of-sync` stays 0);
- no `Resource` has an `AdoptedPeerWithoutResource` Warning Event;
- for LUKS volumes, `blockstor encryption list-passphrases` prints the key ID you checked in step 6, and no `Resource` has a `LUKSKeyMismatch` or `MasterKeyLocked` Event;
- `drbdsetup show` on every node matches the `drbd-before-<node>.txt` you saved in step 3, apart from what the converter's report said would change.

The runbook's [Verify](https://github.com/cozystack/blockstor/blob/v0.4.1/docs/linstor-migration.md#verify-before-declaring-done) section has the full list. Do not go on until every check passes: this is the last step you can roll back from.

## 8. Finish: hand CSI to Blockstor

Remove `blockstorMigration`:

```bash
kubectl patch packages.cozystack.io cozystack.cozystack-platform --type=merge \
  -p '{"spec":{"components":{"platform":{"values":{"storage":{"blockstorMigration":null}}}}}}'
```

The `LinstorCluster` switches to external mode. piraeus-operator deletes linstor-controller, repoints linstor-csi at the Blockstor apiserver and rolls the CSI node pods. linstor-scheduler and linstor-gui move to Blockstor in the same change; each may report one `UpgradeFailed` with `the LinstorCluster has no spec.externalController.url yet` and recover on its own about 30 seconds later.

There is no documented way back from this step.

## 9. Bring the CSI controller back

piraeus-operator repoints the CSI controller but keeps the zero replicas it found. Scale it back to the count you wrote down in step 1:

```bash
kubectl -n cozy-linstor scale deploy/linstor-csi-controller --replicas=<count from step 1>
```

Create a test PVC and check that it binds, and that an existing PVC still mounts read-write. From now on new volumes exist only in Blockstor.

## Rolling back

Up to and including step 7 you can go back to LINSTOR:

1. Set `storage` to `{backend: linstor, acknowledgeBackendChange: linstor}` without `blockstorMigration`, in one change, and wait for the `linstor` HelmRelease. It removes Blockstor's controller, apiserver and satellites.
2. Scale `linstor-controller` to 1.
3. Unlock it with `linstor encryption enter-passphrase`, giving it the `MASTER_PASSPHRASE` from the `linstor-passphrase` Secret. Until then existing LUKS volumes keep working, but a new LUKS volume cannot be created.
4. Scale `linstor-csi-controller` back to its count from step 1.

LINSTOR comes back on the database objects that are still in the cluster. Data on disk was never touched, so for most replicas this is a control-plane-only revert. The exception is a LUKS replica that Blockstor has already moved onto its own dm-crypt mapper, for example after a node reboot; the runbook's [Rollback](https://github.com/cozystack/blockstor/blob/v0.4.1/docs/linstor-migration.md#rollback) section explains how to release it.

The Blockstor custom resources stay behind after a rollback, and nothing reads them under LINSTOR. Do not delete them with a plain `kubectl delete`: a Blockstor satellite holds a finalizer on each `Resource` and `Snapshot`, and deleting one destroys the volume, LINSTOR's included, as soon as the next satellite starts. To try the migration again, start over from step 1 with a fresh dump. The [linstor package README](https://github.com/cozystack/cozystack/blob/main/packages/system/linstor/README.md#moving-a-linstor-cluster-to-blockstor) explains how to handle the leftover objects and the existing keyring on a retry.
