#!/bin/bash
# Cozystack cluster health check, run identically before and after an upgrade.
# Read-only: it only runs get/list, GET requests through the API server and "linstor ... list".
#
# Usage: KUBE_CONTEXT=<context> [KUBECONFIG=<file[:file]>] cozystack-healthcheck.sh [allowlist-file]
# Optional environment: HR_SAMPLE_GAP (seconds over which a HelmRelease must stay Reconciling, default 40),
# RESTART_GAP (seconds between the two restart-counter samples, default 180),
# REQUEST_TIMEOUT (kubectl request timeout, default 60s).
#
# Every section prints "== <name>", the evidence, and one of
#   RESULT <name>: OK (allowed pre-existing: N)
#   RESULT <name>: FAIL (N)
#   RESULT <name>: SKIPPED (not installed)
# and the run ends with "SUMMARY: N section(s) failed" (the exit code is N).
#
# Each finding is one line "<identifier> <details>". Identifier formats:
#   <namespace>/<name>             namespaced objects (pods, HelmReleases, VMs, machines, tenant APIs, ...)
#   <node name>                    nodes
#   pvc/<namespace>/<name>         PersistentVolumeClaims
#   alert/<namespace>/<alertname>  firing critical alerts
#   linstor-node/<node>            LINSTOR satellites that are not online
#   linstor-res/<resource>@<node>  LINSTOR resources that are degraded or disconnected
#   linstor/<what>                 LINSTOR controller problems
#   mgmt-etcd/<what>               management etcd
#   kubevirt/<name>                KubeVirt installation
#   apiserver/<what>               management API server
#   <section>/query-failed         a query failed; the section can not be trusted and never passes
# The allowlist holds known pre-existing failures: one extended regex per line, "#" starts a comment.
# A regex is matched against the identifier only (the first field), so anchor it: ^tenant-foo/bar$.
# shellcheck disable=SC2016 # jq programs use $variables of their own
set -u -o pipefail
export LC_ALL=C

CTX="${KUBE_CONTEXT:?set KUBE_CONTEXT to the management cluster context}"
HR_SAMPLE_GAP="${HR_SAMPLE_GAP:-40}"
RESTART_GAP="${RESTART_GAP:-180}"
REQUEST_TIMEOUT="${REQUEST_TIMEOUT:-60s}"
ALLOW="${1:-healthcheck.allow}"
# kubectl reads KUBECONFIG (including a:b lists) from the environment by itself.
k() { kubectl --context "$CTX" --request-timeout="$REQUEST_TIMEOUT" "$@"; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
FAILS=0 SEC="" SKIPPED=""
P="$TMP/problems"

# ---- helpers -------------------------------------------------------------------------------------
section() { SEC=$1; SKIPPED=""; : > "$P"; echo "== $2"; }
problem() { echo "$*" >> "$P"; }
skip() { echo "skipped: $*"; }
# get <out> <what> <kubectl args...>: fetch into <out>; on failure keep the reason in <out>.err.
get() {
  local out=$1 what=$2; shift 2
  rm -f "$out.err"
  if ! k "$@" > "$out" 2> "$TMP/stderr"; then
    echo "$what: $(grep -v '^$' "$TMP/stderr" | tail -n1 | cut -c1-200)" > "$out.err"; : > "$out"; return 1
  fi
}
# use <file>: succeed if the fetch behind <file> worked, otherwise record a query failure.
use() { if [ -e "$1.err" ]; then problem "$SEC/query-failed $(cat "$1.err")"; return 1; fi; }
# q <out> <what> <kubectl args...>: fetch inside a section.
q() { get "$@"; use "$1"; }
# j <jq args...>: jq that records a query failure when the input can not be parsed.
j() { jq "$@" || problem "$SEC/query-failed parse error in jq output"; }
# has <resource.group>: is this kind served by the cluster? Unknown when discovery failed completely.
has() { [ ! -s "$TMP/api-resources" ] || grep -qxF "$1" "$TMP/api-resources"; }
# first of several alternative kinds that exists, e.g. an API group renamed between releases
first_kind() { local r; for r in "$@"; do if [ -s "$TMP/api-resources" ] && grep -qxF "$r" "$TMP/api-resources"; then echo "$r"; return 0; fi; done; [ -s "$TMP/api-resources" ] || echo "$1"; }

result() {
  local name=$SEC
  awk 'NF && !seen[$0]++' "$P" > "$TMP/lines"
  if [ ! -s "$TMP/lines" ] && [ -n "$SKIPPED" ]; then echo "RESULT $name: SKIPPED (not installed)"; echo; return; fi
  : > "$TMP/hits"
  if [ -s "$TMP/allow.re" ] && [ -s "$TMP/lines" ]; then
    awk '{print $1}' "$TMP/lines" | grep -nEf "$TMP/allow.re" | cut -d: -f1 > "$TMP/hits"
  fi
  awk -v counts="$TMP/counts" -v hits="$TMP/hits" 'FILENAME==hits {hit[$1]=1; next}
    { if ((FNR in hit) && $1 !~ /\/query-failed$/) {print "  ALLOWED " $0; a++} else {print "  FAIL    " $0; b++} }
    END { print a+0, b+0 > counts }' "$TMP/hits" "$TMP/lines"
  local ok bad; read -r ok bad < "$TMP/counts"
  if [ "$bad" -eq 0 ]; then echo "RESULT $name: OK (allowed pre-existing: $ok)"
  else echo "RESULT $name: FAIL ($bad)"; FAILS=$((FAILS+1)); fi
  echo
}

ready_false='([.status.conditions[]?|select(.type=="Ready" and .status=="True")]|length)==0'
ready_msg='((.status.conditions[]?|select(.type=="Ready")|.message) // "no status")'

# ---- setup ---------------------------------------------------------------------------------------
date -u +"Health check at %Y-%m-%dT%H:%M:%SZ"; echo

: > "$TMP/allow.re"
if [ -f "$ALLOW" ]; then
  grep -vE '^[[:space:]]*(#|$)' "$ALLOW" > "$TMP/allow.re"
  grep -Ef "$TMP/allow.re" < /dev/null > /dev/null; [ $? -eq 2 ] && { echo "invalid regex in $ALLOW" >&2; exit 2; }
  echo "allowlist: $ALLOW ($(wc -l < "$TMP/allow.re" | tr -d ' ') patterns)"
else echo "allowlist: $ALLOW not found, no failure is allowed"; fi

# API discovery once: decides which optional components are installed.
DISCOVERY_RC=0
k api-resources -o name > "$TMP/api-resources" 2> "$TMP/discovery.err" || DISCOVERY_RC=$?
if [ ! -s "$TMP/api-resources" ]; then echo "API discovery failed: $(head -c 200 "$TMP/discovery.err")"
elif [ "$DISCOVERY_RC" -ne 0 ]; then echo "API discovery incomplete: $(head -c 200 "$TMP/discovery.err")"; fi
echo

HR=helmreleases.helm.toolkit.fluxcd.io
get "$TMP/pods.json" "pods" get -A pods -o json
get "$TMP/deploy.json" "deployments" get -A deploy -o json
has "$HR" && get "$TMP/hr.json" "helmreleases" get -A "$HR" -o json

# VictoriaMetrics: find a vmselect Service, preferring tenant-root, then any namespace.
VM_NS="" VM_SVC="" VM_PORT=""
if get "$TMP/vmsel.json" "vmselect services" get -A svc -l app.kubernetes.io/name=vmselect -o json; then
  read -r VM_NS VM_SVC VM_PORT < <(jq -r '[.items[] | {ns:.metadata.namespace, n:.metadata.name,
      p:(([.spec.ports[]|select(.name=="http")][0] // .spec.ports[0]).port)}]
    | sort_by((if .ns=="tenant-root" then 0 else 1 end), (if (.n|test("shortterm")) then 0 else 1 end))
    | .[0] // empty | "\(.ns) \(.n) \(.p)"' "$TMP/vmsel.json")
fi
# vmq <promql>: instant query through the API server service proxy, JSON on stdout.
vmq() { k get --raw "/api/v1/namespaces/$VM_NS/services/$VM_SVC:$VM_PORT/proxy/select/0/prometheus/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')"; }
# vm_rows <out> <promql> <jq value expression>: "<namespace>/<member> <value>" rows, sorted.
vm_rows() {
  local out=$1 query=$2 val=$3
  if ! vmq "$query" > "$out.json" 2> "$TMP/stderr"; then problem "$SEC/query-failed victoriametrics $query"; : > "$out"; return 1; fi
  j -r ".data.result[] | \"\((.metric.namespace // ((.metric.job // \"\") | split(\"/\")[0]) // \"\") | if . == \"\" then \"\" else . + \"/\" end)\(.metric.pod // .metric.instance // \"unknown\") \(.value[1] | tonumber? // null | if . == null or isnan then \"nan\" else $val end)\"" "$out.json" | sort > "$out"
}

# ---- nodes ---------------------------------------------------------------------------------------
section nodes "nodes (Ready, no pressure, versions)"
if q "$TMP/nodes.json" "nodes" get nodes -o json; then
  jq -r '"NAME KUBELET OS CORDONED", (.items[] | "\(.metadata.name) \(.status.nodeInfo.kubeletVersion) \(.status.nodeInfo.osImage|gsub(" ";"_")) \(.spec.unschedulable // false)")' "$TMP/nodes.json" | column -t
  j -r '.items[] | .metadata.name as $n | (.status.conditions[]? | select((.type=="Ready" and .status!="True") or (.type!="Ready" and .status=="True")) | "\($n) \(.type)=\(.status)"), (select(.spec.unschedulable==true) | "\($n) cordoned")' "$TMP/nodes.json" >> "$P"
fi
result

# ---- control plane -------------------------------------------------------------------------------
section control-plane "control plane (apiserver readyz, controller-manager, scheduler)"
if k get --raw='/readyz?verbose' > "$TMP/readyz" 2>&1; then grep -vE '^\[\+\]' "$TMP/readyz"; echo "apiserver readyz ok"
else cat "$TMP/readyz"; problem "apiserver/readyz failed"; fi
[ "$DISCOVERY_RC" -ne 0 ] && [ -s "$TMP/api-resources" ] && problem "apiserver/discovery incomplete: $(tr '\n' ' ' < "$TMP/discovery.err" | cut -c1-160)"
if use "$TMP/pods.json"; then
  jq -r '.items[] | select(.metadata.namespace=="kube-system" and (.metadata.name|test("^kube-(apiserver|controller-manager|scheduler)-"))) | "  \(.metadata.name) \(.status.phase) \(.spec.nodeName)"' "$TMP/pods.json"
  j -r '.items[] | select(.metadata.namespace=="kube-system" and (.metadata.name|test("^kube-(apiserver|controller-manager|scheduler)-"))) | select(([.status.containerStatuses[]?|select(.ready)]|length)==0) | "kube-system/\(.metadata.name) notready"' "$TMP/pods.json" >> "$P"
fi
result

# ---- etcd ----------------------------------------------------------------------------------------
section etcd "etcd (management etcd through the apiserver; tenant etcd clusters through their metrics)"
if k get --raw='/readyz/etcd' > /dev/null 2>&1; then echo "management etcd: apiserver /readyz/etcd ok"; else problem "mgmt-etcd/readyz failed"; fi
ETCD=$(first_kind etcdclusters.etcd-operator.cozystack.io etcdclusters.etcd.aenix.io)
if [ -n "$ETCD" ]; then
  if q "$TMP/etcd.json" "$ETCD" get -A "$ETCD" -o json; then
    jq -r '.items[] | "  etcdcluster \(.metadata.namespace)/\(.metadata.name) replicas=\(.spec.replicas // "-") readyMembers=\(.status.readyMembers // "-")"' "$TMP/etcd.json"
    # the older operator reports Ready, the newer one Available and Degraded: accept either
    j -r '.items[] | ([.status.conditions[]? | {(.type): .status}] | add // {}) as $c
      | select(($c.Ready // $c.Available // "False") != "True" or $c.Degraded == "True")
      | "\(.metadata.namespace)/\(.metadata.name) etcdcluster not healthy: Ready=\($c.Ready // "-") Available=\($c.Available // "-") Degraded=\($c.Degraded // "-")"' "$TMP/etcd.json" >> "$P"
  fi
else skip "etcd-operator EtcdCluster not installed"; fi
if [ -z "$VM_SVC" ]; then skip "no vmselect Service found, etcd metrics not checked"
else
  echo "metrics from $VM_NS/$VM_SVC:$VM_PORT"
  # the job label of the management API server differs between installations: discover it
  APIJOBS=""
  if vmq 'count by (job)(etcd_request_duration_seconds_bucket)' > "$TMP/jobs.json" 2> /dev/null; then
    APIJOBS=$(jq -r '[.data.result[].metric.job // empty | select(test("apiserver") and (contains("/")|not))] | join("|")' "$TMP/jobs.json")
  else problem "etcd/query-failed victoriametrics apiserver job discovery"; fi
  if [ -n "$APIJOBS" ]; then
    echo "management etcd, p99 apiserver->etcd request latency (5m, job=~\"$APIJOBS\"), seconds:"
    vm_rows "$TMP/lat" "histogram_quantile(0.99, sum by (instance,le)(rate(etcd_request_duration_seconds_bucket{job=~\"$APIJOBS\"}[5m])))" '. * 1000 | floor / 1000' && sed 's/^/  /' "$TMP/lat"
    awk '$2 != "nan" && $2 > 0.5 {print "mgmt-etcd/" $1 " p99 request latency " $2 "s"}' "$TMP/lat" >> "$P"
  else skip "no apiserver etcd_request_duration_seconds metrics in VictoriaMetrics"; fi
  echo "tenant etcd members: has_leader, leader changes 1h, p99 WAL fsync and backend commit (5m, ms), db MB / quota MB:"
  vm_rows "$TMP/e1" 'etcd_server_has_leader' '.'
  vm_rows "$TMP/e2" 'increase(etcd_server_leader_changes_seen_total[1h])' 'floor'
  vm_rows "$TMP/e3" 'histogram_quantile(0.99, sum by (job,namespace,pod,instance,le)(rate(etcd_disk_wal_fsync_duration_seconds_bucket[5m])))*1000' '. * 10 | floor / 10'
  vm_rows "$TMP/e4" 'histogram_quantile(0.99, sum by (job,namespace,pod,instance,le)(rate(etcd_disk_backend_commit_duration_seconds_bucket[5m])))*1000' '. * 10 | floor / 10'
  vm_rows "$TMP/e5" 'etcd_mvcc_db_total_size_in_bytes/1e6' 'floor'
  vm_rows "$TMP/e6" 'etcd_server_quota_backend_bytes/1e6' 'floor'
  # full outer join: a member that lacks one of the metrics is shown with "-" and reported
  awk -v problems="$P" '
    { f = FILENAME; sub(/.*\/e/, "", f); v[$1, f] = $2; if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 } }
    END {
      print "member leader changes1h fsync_p99_ms commit_p99_ms db_MB quota_MB"
      for (i = 1; i <= n; i++) {
        m = order[i]; line = m; miss = ""
        for (c = 1; c <= 6; c++) { x = ((m, c) in v) ? v[m, c] : "-"; val[c] = x; line = line " " x; if (x == "-") miss = miss " m" c }
        print line
        if (miss != "") print m " missing metrics:" miss > problems
        bad = (val[1] != "-" && val[1] != 1) || (val[2] ~ /^[0-9.]+$/ && val[2] > 2) || (val[3] ~ /^[0-9.]+$/ && val[3] > 100) \
           || (val[4] ~ /^[0-9.]+$/ && val[4] > 250) || (val[5] ~ /^[0-9.]+$/ && val[6] ~ /^[0-9.]+$/ && val[5] > 0.8 * val[6])
        if (bad) print m " leader=" val[1] " changes=" val[2] " fsync=" val[3] "ms commit=" val[4] "ms db=" val[5] "MB" > problems
      }
    }' "$TMP/e1" "$TMP/e2" "$TMP/e3" "$TMP/e4" "$TMP/e5" "$TMP/e6" | sort -k1,1 | column -t | sed 's/^/  /'
  echo "  (m1..m6 in a 'missing metrics' finding refer to the six columns after the member name)"
fi
result

# ---- packages ------------------------------------------------------------------------------------
section packages "Packages (all Ready)"
if ! has packages.cozystack.io; then SKIPPED=1; skip "packages.cozystack.io not installed"
elif q "$TMP/pkg.json" "packages" get packages.cozystack.io -o json; then
  echo "Packages: $(jq '.items|length' "$TMP/pkg.json")"
  j -r ".items[] | select($ready_false) | \"\(.metadata.name) \($ready_msg)\"" "$TMP/pkg.json" >> "$P"
fi
result

# ---- HelmReleases --------------------------------------------------------------------------------
section helmreleases "HelmReleases (Ready, not suspended, not reconciling)"
if ! has "$HR"; then SKIPPED=1; skip "$HR not installed"
elif use "$TMP/hr.json"; then
  echo "HelmReleases: $(jq '.items|length' "$TMP/hr.json")"
  j -r ".items[] | \"\(.metadata.namespace)/\(.metadata.name)\" as \$id
    | ( select(.spec.suspend==true) | \"\(\$id) suspended\" ),
      ( select($ready_false) | \"\(\$id) notready: \(${ready_msg}[0:160])\" )" "$TMP/hr.json" > "$TMP/hrf"
  # a release counts as rolling out only if it is Reconciling in three samples over HR_SAMPLE_GAP seconds
  reconciling='.items[] | select(.status.conditions[]?|select(.type=="Reconciling" and .status=="True")) | "\(.metadata.namespace)/\(.metadata.name)"'
  j -r "$reconciling" "$TMP/hr.json" | sort -u > "$TMP/rc1"
  for i in 2 3; do
    sleep $((HR_SAMPLE_GAP / 2))
    : > "$TMP/rc$i"
    if q "$TMP/hr$i.json" "helmreleases sample $i" get -A "$HR" -o json; then j -r "$reconciling" "$TMP/hr$i.json" | sort -u > "$TMP/rc$i"; fi
  done
  comm -12 "$TMP/rc1" "$TMP/rc2" | comm -12 - "$TMP/rc3" | sed "s/\$/ reconciling (in 3 samples over $HR_SAMPLE_GAP s)/" >> "$TMP/hrf"
  sort -u "$TMP/hrf" >> "$P"
fi
result

# ---- Flux sources --------------------------------------------------------------------------------
section flux-sources "Flux controllers and sources"
use "$TMP/deploy.json" && jq -r '.items[] | select(.metadata.name|test("^(flux|source-controller|helm-controller|kustomize-controller|notification-controller)")) | "  \(.metadata.namespace)/\(.metadata.name) \(.status.readyReplicas // 0)/\(.spec.replicas // 1)"' "$TMP/deploy.json"
found=0
for r in helmrepositories.source.toolkit.fluxcd.io ocirepositories.source.toolkit.fluxcd.io gitrepositories.source.toolkit.fluxcd.io helmcharts.source.toolkit.fluxcd.io externalartifacts.source.toolkit.fluxcd.io kustomizations.kustomize.toolkit.fluxcd.io; do
  has "$r" || continue
  found=1
  if q "$TMP/src.json" "$r" get -A "$r" -o json; then
    echo "${r%%.*}: $(jq '.items|length' "$TMP/src.json")"
    j -r --arg r "${r%%.*}" ".items[] | select($ready_false) | \"\(.metadata.namespace)/\(.metadata.name) \(\$r) notready: \(${ready_msg}[0:140])\"" "$TMP/src.json" >> "$P"
  fi
done
[ "$found" -eq 0 ] && { SKIPPED=1; skip "Flux source and kustomize APIs not installed"; }
result

# ---- pods ----------------------------------------------------------------------------------------
section pods "Pods (no CrashLoop/Error/Pending/ImagePull, all containers ready)"
if use "$TMP/pods.json"; then
  echo "Pods: $(jq '.items|length' "$TMP/pods.json")"
  j -r '.items[] | select(.status.phase!="Succeeded") | "\(.metadata.namespace)/\(.metadata.name)" as $id
    | ([.status.containerStatuses[]?, .status.initContainerStatuses[]? | .state.waiting.reason // empty] | map(select(.!="PodInitializing" and .!="ContainerCreating")) | unique) as $w
    | if .status.phase=="Pending" then "\($id) Pending \($w|join(","))"
      elif .status.phase=="Failed" then empty
      elif ($w|length)>0 then "\($id) \($w|join(","))"
      elif .status.phase=="Running" and ([.status.containerStatuses[]?|select(.ready|not)]|length)>0 and (.metadata.deletionTimestamp==null) then "\($id) notready"
      else empty end' "$TMP/pods.json" >> "$P"
fi
result
if [ ! -e "$TMP/pods.json.err" ]; then
  echo "(information) pods in phase Failed, left over from finished Jobs or evictions, not running anything:"
  jq -r '.items[] | select(.status.phase=="Failed") | "  \(.metadata.namespace)/\(.metadata.name) owner=\(.metadata.ownerReferences[0].kind // "none") \(.status.reason // "")"' "$TMP/pods.json"
  echo
fi

# ---- restarts ------------------------------------------------------------------------------------
section restarts "Restart counters (pods whose restarts grew between two samples ${RESTART_GAP}s apart)"
restarts='.items[] | "\(.metadata.namespace)/\(.metadata.name) \([.status.containerStatuses[]?.restartCount]|add // 0)"'
if use "$TMP/pods.json"; then
  j -r "$restarts" "$TMP/pods.json" | sort > "$TMP/r1"
  sleep "$RESTART_GAP"
  if q "$TMP/pods2.json" "pods second sample" get -A pods -o json; then
    j -r "$restarts" "$TMP/pods2.json" | sort > "$TMP/r2"
    join "$TMP/r1" "$TMP/r2" | awk '$3>$2 {print $1" restarts "$2"->"$3}' >> "$P"
  fi
fi
result

# ---- workloads -----------------------------------------------------------------------------------
section workloads "Workloads at desired replicas (Deployments, StatefulSets, DaemonSets)"
use "$TMP/deploy.json" && j -r '.items[] | select((.spec.replicas//1)>0 and ((.status.availableReplicas//0)<(.spec.replicas//1) or (.status.updatedReplicas//0)<(.spec.replicas//1))) | "\(.metadata.namespace)/\(.metadata.name) deploy \(.status.availableReplicas//0)/\(.spec.replicas//1)"' "$TMP/deploy.json" >> "$P"
q "$TMP/sts.json" "statefulsets" get -A sts -o json && j -r '.items[] | select((.spec.replicas//1)>0 and (.status.readyReplicas//0)<(.spec.replicas//1)) | "\(.metadata.namespace)/\(.metadata.name) sts \(.status.readyReplicas//0)/\(.spec.replicas//1)"' "$TMP/sts.json" >> "$P"
q "$TMP/ds.json" "daemonsets" get -A ds -o json && j -r '.items[] | select((.status.numberReady//0)<(.status.desiredNumberScheduled//0) or (.status.updatedNumberScheduled//0)<(.status.desiredNumberScheduled//0)) | "\(.metadata.namespace)/\(.metadata.name) ds \(.status.numberReady//0)/\(.status.desiredNumberScheduled//0)"' "$TMP/ds.json" >> "$P"
result

# ---- networking ----------------------------------------------------------------------------------
section networking "Networking: Cilium, Kube-OVN, MetalLB, ingress"
# network components are recognised by their app label, in whatever namespace the variant puts them
netapp='(.metadata.labels["app.kubernetes.io/name"] // .metadata.labels.app // .metadata.labels["k8s-app"] // "") | test("^(cilium|kube-ovn|ovn-|ovs|metallb|speaker|ingress-nginx)")'
[ -e "$TMP/ds.json.err" ] || jq -r ".items[] | select(.spec.template | $netapp) | \"  ds \(.metadata.namespace)/\(.metadata.name) desired=\(.status.desiredNumberScheduled//0) ready=\(.status.numberReady//0)\"" "$TMP/ds.json"
use "$TMP/deploy.json" && jq -r ".items[] | select(.spec.template | $netapp) | \"  deploy \(.metadata.namespace)/\(.metadata.name) \(.status.readyReplicas//0)/\(.spec.replicas//1)\"" "$TMP/deploy.json"
use "$TMP/pods.json" && j -r ".items[] | select($netapp) | select(.status.phase!=\"Running\" and .status.phase!=\"Succeeded\") | \"\(.metadata.namespace)/\(.metadata.name) \(.status.phase)\"" "$TMP/pods.json" >> "$P"
result

# ---- storage -------------------------------------------------------------------------------------
section storage "Storage: LINSTOR nodes, storage pools, resources (no degraded/outdated/disconnected), PVC resizes"
if has linstorclusters.piraeus.io || has linstorsatellites.piraeus.io; then
  LP=""
  use "$TMP/pods.json" && read -r LNS LP LC < <(jq -r '[.items[] | select(.metadata.labels["app.kubernetes.io/component"]=="linstor-controller" and .status.phase=="Running")][0] // empty
    | "\(.metadata.namespace) \(.metadata.name) \(([.spec.containers[].name|select(test("linstor-controller"))][0]) // .spec.containers[0].name)"' "$TMP/pods.json")
  if [ -n "$LP" ]; then
    echo "controller: $LNS/$LP"
    L() { k -n "$LNS" exec "$LP" -c "$LC" -- linstor -m --no-color "$@"; }
    if L node list > "$TMP/ln.json" 2> "$TMP/stderr" && jq -e . "$TMP/ln.json" > /dev/null 2>&1; then
      jq -r '"NODE TYPE STATE", (.[0][] | "\(.name) \(.type) \(.connection_status)")' "$TMP/ln.json" | column -t | sed 's/^/  /'
      j -r '.[0][] | select(.connection_status!="ONLINE") | "linstor-node/\(.name) \(.connection_status)"' "$TMP/ln.json" >> "$P"
    else problem "storage/query-failed linstor node list"; fi
    if L resource list > "$TMP/lr.json" 2> "$TMP/stderr" && jq -e . "$TMP/lr.json" > /dev/null 2>&1; then
      echo "LINSTOR resources: $(jq '.[0]|length' "$TMP/lr.json")"
      # a DRBD replica is faulty when a volume is not UpToDate/Diskless or a peer connection is down
      j -r '.[0][] | select(.layer_object.type=="DRBD") | "linstor-res/\(.name)@\(.node_name)" as $id
        | ([.volumes[]? | .state.disk_state // "unknown" | select(.!="UpToDate" and .!="Diskless" and .!="TieBreaker")] | unique) as $d
        | ([.layer_object.drbd.connections // {} | to_entries[] | select(.value.connected!=true) | "\(.key):\(.value.message)"]) as $c
        | select(($d|length)>0 or ($c|length)>0) | "\($id) disk=\($d|join(",")) conns=\($c|join(","))"' "$TMP/lr.json" > "$TMP/lf"
      echo "faulty resources: $(wc -l < "$TMP/lf" | tr -d ' ')"; sed 's/^/  /' "$TMP/lf"; cat "$TMP/lf" >> "$P"
    else problem "storage/query-failed linstor resource list"; fi
    if L storage-pool list > "$TMP/sp.json" 2> "$TMP/stderr" && jq -e . "$TMP/sp.json" > /dev/null 2>&1; then
      jq -r '"POOL NODE DRIVER FREE_GiB TOTAL_GiB", (.[0][] | select(.provider_kind!="DISKLESS") | "\(.storage_pool_name) \(.node_name) \(.provider_kind) \((.free_capacity//0)/1048576|floor) \((.total_capacity//0)/1048576|floor)")' "$TMP/sp.json" | column -t | sed 's/^/  /'
      j -r '.[0][] | select((.reports // []) | map(select(.ret_code < 0)) | length > 0) | "linstor-pool/\(.storage_pool_name)@\(.node_name) has error reports"' "$TMP/sp.json" >> "$P"
    else problem "storage/query-failed linstor storage-pool list"; fi
    if L error-reports list --since 1d > "$TMP/er.json" 2> /dev/null; then echo "LINSTOR error reports in the last day: $(jq 'length' "$TMP/er.json" 2> /dev/null || echo '?')"; fi
  else problem "linstor/controller no running linstor-controller pod"; fi
else skip "LINSTOR (piraeus.io) not installed"; fi
q "$TMP/pvc.json" "pvcs" get -A pvc -o json && j -r '.items[] | select(.status.phase!="Bound" or ((.status.conditions//[])|map(.type)|any(test("Resiz")))) | "pvc/\(.metadata.namespace)/\(.metadata.name) \(.status.phase) \([.status.conditions[]?.type]|join(","))"' "$TMP/pvc.json" >> "$P"
result

# ---- KubeVirt ------------------------------------------------------------------------------------
section kubevirt "KubeVirt: components, VMs, VMIs, live migrations"
if ! has virtualmachines.kubevirt.io; then SKIPPED=1; skip "KubeVirt not installed"
else
  if q "$TMP/kv.json" "kubevirt" get -A kubevirts.kubevirt.io -o json; then
    jq -r '.items[] | "  kubevirt \(.metadata.namespace)/\(.metadata.name) \(.status.phase)"' "$TMP/kv.json"
    j -r '.items[] | select(.status.phase!="Deployed") | "kubevirt/\(.metadata.name) \(.status.phase)"' "$TMP/kv.json" >> "$P"
  fi
  if q "$TMP/vm.json" "virtualmachines" get -A virtualmachines.kubevirt.io -o json; then
    jq -r '[.items[] | .status.printableStatus // "Unknown"] | group_by(.) | .[] | "  VM status: \(length) \(.[0])"' "$TMP/vm.json"
    # only VMs that should run are checked; Halted, Manual and Once leave the power state to the user
    j -r '.items[] | (.spec.runStrategy // (if .spec.running then "Always" else "Halted" end)) as $s
      | select(($s=="Always" or $s=="RerunOnFailure") and .status.printableStatus!="Running")
      | "\(.metadata.namespace)/\(.metadata.name) vm \(.status.printableStatus // "Unknown") (runStrategy \($s))"' "$TMP/vm.json" >> "$P"
  fi
  q "$TMP/vmi.json" "virtualmachineinstances" get -A virtualmachineinstances.kubevirt.io -o json && echo "VMIs: $(jq '.items|length' "$TMP/vmi.json")"
  q "$TMP/vmim.json" "migrations" get -A virtualmachineinstancemigrations.kubevirt.io -o json && j -r '.items[] | select(.status.phase!="Succeeded" and .status.phase!="Failed") | "\(.metadata.namespace)/\(.metadata.name) vmim \(.status.phase)"' "$TMP/vmim.json" >> "$P"
fi
result

# ---- tenant clusters -----------------------------------------------------------------------------
section tenant-clusters "Tenant Kubernetes clusters (Kamaji control planes, CAPI machines, apps)"
TCP=tenantcontrolplanes.kamaji.clastix.io found=0
if has "$TCP"; then found=1
  if q "$TMP/tcp.json" "tenantcontrolplanes" get -A "$TCP" -o json; then
    jq -r '"NAMESPACE NAME VERSION STATUS", (.items[] | "\(.metadata.namespace) \(.metadata.name) \(.spec.kubernetes.version) \(.status.kubernetesResources.version.status // "-")")' "$TMP/tcp.json" | column -t
    j -r '.items[] | select(.status.kubernetesResources.version.status!="Ready") | "\(.metadata.namespace)/\(.metadata.name) tcp \(.status.kubernetesResources.version.status // "no status")"' "$TMP/tcp.json" >> "$P"
  fi
else skip "Kamaji not installed"; fi
if has machines.cluster.x-k8s.io; then found=1
  if q "$TMP/md.json" "machinedeployments" get -A machinedeployments.cluster.x-k8s.io -o json; then
    jq -r '"NAMESPACE MACHINEDEPLOYMENT DESIRED READY PHASE", (.items[] | "\(.metadata.namespace) \(.metadata.name) \(.spec.replicas // 0) \(.status.readyReplicas // 0) \(.status.phase // "-")")' "$TMP/md.json" | column -t
  fi
  q "$TMP/m.json" "machines" get -A machines.cluster.x-k8s.io -o json && j -r '.items[] | select(.status.phase!="Running" or .metadata.deletionTimestamp!=null) | "\(.metadata.namespace)/\(.metadata.name) machine \(.status.phase // "no status")\(if .metadata.deletionTimestamp then " deleting" else "" end)"' "$TMP/m.json" >> "$P"
else skip "Cluster API not installed"; fi
if has kuberneteses.apps.cozystack.io; then found=1
  q "$TMP/kapp.json" "kubernetes apps" get -A kuberneteses.apps.cozystack.io -o json && j -r ".items[] | select($ready_false) | \"\(.metadata.namespace)/\(.metadata.name) kubernetes-app notready\"" "$TMP/kapp.json" >> "$P"
fi
if has workloadmonitors.cozystack.io; then
  q "$TMP/wm.json" "workloadmonitors" get -A workloadmonitors.cozystack.io -o json && j -r '.items[] | select(.status.operational==false) | "\(.metadata.namespace)/\(.metadata.name) workloadmonitor not operational"' "$TMP/wm.json" >> "$P"
fi
[ "$found" -eq 0 ] && SKIPPED=1
result

# ---- tenant cluster APIs -------------------------------------------------------------------------
section tenant-cluster-apis "Tenant cluster APIs (readyz and node readiness through each admin kubeconfig)"
if ! has "$TCP"; then SKIPPED=1; skip "Kamaji not installed"
elif use "$TMP/tcp.json"; then
  tk() { kubectl --kubeconfig "$kcf" --request-timeout=15s "$@"; }
  while read -r ns name st secret; do
    [ -n "$ns" ] || continue
    id="$ns/$name"
    # A quick probe through the management API service proxy tells a control plane that is down
    # (no endpoints, e.g. a hibernated cluster) from one that is up, without waiting for timeouts.
    proxy=$(k --request-timeout=15s get --raw "/api/v1/namespaces/$ns/services/https:$name:6443/proxy/readyz" 2>&1 | head -1)
    case "$proxy" in *"(ServiceUnavailable)"*|*"(NotFound)"*)
      echo "$id status=$st readyz=${proxy:0:60}"; problem "$id api down: ${proxy:0:80}"; continue;; esac
    if ! k -n "$ns" get secret "$secret" -o json > "$TMP/secret.json" 2> "$TMP/stderr"; then
      if grep -q NotFound "$TMP/stderr"; then echo "$id status=$st admin kubeconfig secret $secret not found"; problem "$id kubeconfig secret $secret not found"
      else echo "$id status=$st admin kubeconfig secret $secret not readable"; problem "$SEC/query-failed secret $ns/$secret: $(head -c 120 "$TMP/stderr" | tr '\n' ' ')"; fi
      rm -f "$TMP/secret.json"; continue
    fi
    # the admin kubeconfig holds credentials: a private temporary file, removed right after use
    kcf=$(mktemp "$TMP/kubeconfig.XXXXXX"); chmod 600 "$kcf"
    jq -r '.data["super-admin.conf"] // .data["admin.conf"] // empty | @base64d' "$TMP/secret.json" > "$kcf" 2> /dev/null
    rm -f "$TMP/secret.json"
    if [ ! -s "$kcf" ]; then
      echo "$id status=$st secret $secret has no super-admin.conf or admin.conf"; problem "$id kubeconfig secret $secret has no kubeconfig"
    elif code=$(tk get --raw /readyz 2>&1 | head -1); [ "$code" != "ok" ]; then
      echo "$id status=$st readyz=${code:0:60} (through the management service proxy: ${proxy:0:40})"
      problem "$id api readyz=${code:0:80}"
    elif tk get nodes -o json > "$TMP/tnodes.json" 2> "$TMP/stderr"; then
      nodes=$(jq -r '"\([.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True"))]|length)/\(.items|length)"' "$TMP/tnodes.json")
      echo "$id status=$st readyz=ok readyNodes=$nodes"
      j -r --arg id "$id" '.items[] | select(any(.status.conditions[]?; .type=="Ready" and .status=="True")|not) | "\($id) node \(.metadata.name) notready"' "$TMP/tnodes.json" >> "$P"
      [ "${nodes#*/}" = "0" ] && problem "$id no nodes"
    else
      echo "$id status=$st readyz=ok readyNodes=?"; problem "$SEC/query-failed nodes of $id: $(head -c 120 "$TMP/stderr" | tr '\n' ' ')"
    fi
    rm -f "$kcf"
  done < <(jq -r '.items[] | "\(.metadata.namespace) \(.metadata.name) \(.status.kubernetesResources.version.status // "-") \(.status.kubeconfig.admin.secretName // "\(.metadata.name)-admin-kubeconfig")"' "$TMP/tcp.json")
fi
result

# ---- monitoring ----------------------------------------------------------------------------------
section monitoring "Monitoring: VictoriaMetrics, Grafana, Alerta, firing critical alerts"
if [ -e "$TMP/vmsel.json.err" ]; then use "$TMP/vmsel.json"
elif [ -z "$VM_SVC" ]; then SKIPPED=1; skip "no vmselect Service found (VictoriaMetrics not installed)"
else
  echo "vmselect: $VM_NS/$VM_SVC:$VM_PORT"
  for r in vmclusters.operator.victoriametrics.com vmalerts.operator.victoriametrics.com vmalertmanagers.operator.victoriametrics.com; do
    has "$r" && k -n "$VM_NS" get "$r" 2> /dev/null
  done
  use "$TMP/deploy.json" && jq -r --arg ns "$VM_NS" '.items[] | select(.metadata.namespace==$ns and (.metadata.name|test("grafana|alerta"))) | "  \(.metadata.name) \(.status.readyReplicas // 0)/\(.spec.replicas // 1)"' "$TMP/deploy.json"
  if vmq 'ALERTS{alertstate="firing",severity=~"critical"}' > "$TMP/al.json" 2> /dev/null; then
    j -r '.data.result[]? | "alert/\(.metric.namespace // "-")/\(.metric.alertname) \(.metric.pod // .metric.instance // "")"' "$TMP/al.json" | sort -u > "$TMP/alerts"
    sed 's/^/  /' "$TMP/alerts"; echo "firing critical alerts: $(wc -l < "$TMP/alerts" | tr -d ' ')"
    cat "$TMP/alerts" >> "$P"
  else problem "monitoring/query-failed victoriametrics ALERTS"; fi
fi
result

# ---- certificates --------------------------------------------------------------------------------
section certificates "cert-manager certificates (Ready, not expiring within 14 days)"
if ! has certificates.cert-manager.io; then SKIPPED=1; skip "cert-manager not installed"
elif q "$TMP/cert.json" "certificates" get -A certificates.cert-manager.io -o json; then
  echo "Certificates: $(jq '.items|length' "$TMP/cert.json")"
  lim=$(date -u -v+14d +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -d '+14 days' +%Y-%m-%dT%H:%M:%SZ)
  j -r --arg lim "$lim" ".items[] | \"\(.metadata.namespace)/\(.metadata.name)\" as \$id | (select($ready_false) | \"\(\$id) notready\"), (select((.status.notAfter//\"9999\") < \$lim) | \"\(\$id) expires \(.status.notAfter)\")" "$TMP/cert.json" >> "$P"
fi
result

# ---- backups -------------------------------------------------------------------------------------
section backups "Backups (Velero, backup classes, recent backup jobs)"
if ! has backupstoragelocations.velero.io; then SKIPPED=1; skip "Velero not installed"
else
  if q "$TMP/bsl.json" "backupstoragelocations" get -A backupstoragelocations.velero.io -o json; then
    jq -r '.items[] | "  bsl \(.metadata.namespace)/\(.metadata.name) \(.status.phase // "-")"' "$TMP/bsl.json"
    j -r '.items[] | select(.status.phase!="Available") | "\(.metadata.namespace)/\(.metadata.name) bsl \(.status.phase // "no status")"' "$TMP/bsl.json" >> "$P"
  fi
  has schedules.velero.io && k get schedules.velero.io -A 2> /dev/null | head
  has backups.velero.io && k get backups.velero.io -A --sort-by=.metadata.creationTimestamp 2> /dev/null | tail -5
fi
has backupclasses.backups.cozystack.io && k get backupclasses.backups.cozystack.io -A 2> /dev/null
has plans.backups.cozystack.io && k get plans.backups.cozystack.io -A 2> /dev/null | head
result

echo "== Jobs running now"
if get "$TMP/jobs.json" "jobs" get -A jobs -o json; then
  jq -r '.items[] | select((.status.active//0)>0) | "\(.metadata.namespace)/\(.metadata.name) active since \(.status.startTime)"' "$TMP/jobs.json"
else cat "$TMP/jobs.json.err"; fi
echo
echo "SUMMARY: $FAILS section(s) failed"
exit $FAILS
