#!/usr/bin/env bash
# Undo tenants-stop.sh from the saved state: restore replicas, run strategies,
# control plane replicas, wake CNPG, then resume HelmReleases.
# Usage: KUBE_CONTEXT=<context> [STATE_DIR=<dir>] tenants-start.sh tenant-a tenant-b ...
set -euo pipefail
K="kubectl --context ${KUBE_CONTEXT:?set KUBE_CONTEXT to the management cluster context}"
DIR="${STATE_DIR:-./tenant-state}"; mkdir -p "$DIR"
for ns in "$@"; do
  echo "== $ns"
  python3 - "$DIR/state-$ns.json" <<'PY' | while read -r cmd; do eval "$K -n $ns $cmd" >/dev/null; done
import json,sys,shlex
for i in json.load(open(sys.argv[1]))["items"]:
    k=i["kind"]; n=i["metadata"]["name"]; s=i.get("spec",{})
    if k in ("Deployment","StatefulSet") and not i["metadata"].get("ownerReferences"):
        print(f"scale {k.lower()}/{n} --replicas={s.get('replicas',1)}")
    elif k=="VirtualMachine":
        rs=s.get("runStrategy") or ("Always" if s.get("running") else "Halted")
        print("patch vm.kubevirt.io/"+n+" --type merge -p "+shlex.quote(json.dumps({"spec":{"runStrategy":rs}})))
    elif k=="KamajiControlPlane":
        print("patch kamajicontrolplanes.controlplane.cluster.x-k8s.io/"+n+" --type merge -p "+shlex.quote(json.dumps({"spec":{"replicas":s.get("replicas",2)}})))
        # paused CAPI clusters do not propagate KCP replicas, so restore the TenantControlPlane too
        print("patch tenantcontrolplanes.kamaji.clastix.io/"+n+" --type merge -p "+shlex.quote(json.dumps({"spec":{"controlPlane":{"deployment":{"replicas":s.get("replicas",2)}}}})))
    elif k=="Cluster":
        print(f"annotate clusters.postgresql.cnpg.io/{n} cnpg.io/hibernation-")
for i in json.load(open(sys.argv[1]))["items"]:
    if i["kind"]=="HelmRelease" and not i["spec"].get("suspend"):
        print("patch helmreleases.helm.toolkit.fluxcd.io/"+i["metadata"]["name"]+" --type merge -p "+shlex.quote('{"spec":{"suspend":false}}'))
PY
  echo "started $ns"
done
