#!/usr/bin/env bash
# Stop tenants for the upgrade without losing data: suspend their HelmReleases,
# hibernate CNPG databases, halt VMs, scale control planes and apps to zero.
# Saves the previous state to $STATE_DIR/state-<namespace>.json (default ./tenant-state) for tenants-start.sh.
# Usage: KUBE_CONTEXT=<context> [STATE_DIR=<dir>] tenants-stop.sh tenant-a tenant-b ...
set -euo pipefail
K="kubectl --context ${KUBE_CONTEXT:?set KUBE_CONTEXT to the management cluster context}"
DIR="${STATE_DIR:-./tenant-state}"; mkdir -p "$DIR"
for ns in "$@"; do
  echo "== $ns"
  $K -n "$ns" get helmreleases.helm.toolkit.fluxcd.io,deploy,sts,vm.kubevirt.io,kamajicontrolplanes.controlplane.cluster.x-k8s.io,clusters.postgresql.cnpg.io -o json > "$DIR/state-$ns.json"
  for hr in $($K -n "$ns" get helmreleases.helm.toolkit.fluxcd.io -o name); do
    $K -n "$ns" patch "$hr" --type merge -p '{"spec":{"suspend":true}}' >/dev/null
  done
  for c in $($K -n "$ns" get clusters.postgresql.cnpg.io -o name); do
    $K -n "$ns" annotate "$c" cnpg.io/hibernation=on --overwrite >/dev/null
  done
  for vm in $($K -n "$ns" get vm.kubevirt.io -o name); do
    $K -n "$ns" patch "$vm" --type merge -p '{"spec":{"runStrategy":"Halted"}}' >/dev/null
  done
  for t in $($K -n "$ns" get kamajicontrolplanes.controlplane.cluster.x-k8s.io -o name); do
    $K -n "$ns" patch "$t" --type merge -p '{"spec":{"replicas":0}}' >/dev/null
    $K -n "$ns" patch "tenantcontrolplanes.kamaji.clastix.io/${t##*/}" --type merge -p '{"spec":{"controlPlane":{"deployment":{"replicas":0}}}}' >/dev/null 2>&1 || true
  done
  # plain deployments/statefulsets (not owned by operators that would revert them)
  $K -n "$ns" get deploy,sts -o json | python3 -c '
import json,sys
for i in json.load(sys.stdin)["items"]:
    o=i["metadata"].get("ownerReferences") or []
    if o: continue
    print(i["kind"].lower()+"/"+i["metadata"]["name"])' | while read -r w; do
    $K -n "$ns" scale "$w" --replicas=0 >/dev/null
  done
  echo "stopped $ns"
done
