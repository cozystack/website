---
title: "Switching a cluster from ingress-nginx to Gateway API"
linkTitle: "Switch to Gateway API"
description: "Move the management cluster from ingress-nginx to Gateway API alone: what blocks the switch, the order of steps, how long hostnames are down, verification, rollback and known gaps."
weight: 17
---

This runbook removes ingress-nginx from the root tenant of a running cluster and publishes everything through the tenant Gateway. **It is an outage of several minutes for every published hostname, so plan a maintenance window.** For how the Gateway works, see [Gateway API]({{% ref "/docs/next/networking/gateway-api" %}}).

Nothing here happens by itself. A version upgrade keeps ingress-nginx, and there are two separate steps:

1. Upgrade the platform version with your values unchanged.
2. Switch, by changing values, when you are ready.

**Where the numbers come from.** Times and failure counts were measured on one test cluster: three nodes, published on node addresses (`publishing.externalIPs`), HTTP-01 certificates from Let's Encrypt, nine published hostnames, and no tenant with an ingress of its own. Expect other values on yours. Statements that follow from the code or from another project's documentation but were not tried on a cluster are marked **Not measured**.

## Before you start

Set the context once. Every command below uses it.

```bash
export CTX=<your-context>
export DOMAIN=example.org   # publishing.host
```

Save the platform values and the list of published hostnames. You need both for verification and rollback.

```bash
kubectl --context "$CTX" get packages.cozystack.io cozystack.cozystack-platform --output yaml > platform-before.yaml
kubectl --context "$CTX" get ingresses.networking.k8s.io --all-namespaces --output wide > ingresses-before.txt
```

Anything in `ingresses-before.txt` that you or a tenant created by hand has no replacement. It stops working when ingress-nginx goes and needs a route of its own first.

### Platform settings that block the switch

```bash
kubectl --context "$CTX" get packages.cozystack.io cozystack.cozystack-platform --output json \
  | jq '.spec.components.platform.values | {publishing, gateway, ingress}'
```

A setting missing from the output has its default.

| Setting | Why it matters | What to do |
| --- | --- | --- |
| `publishing.proxyProtocol: true` | The platform configures PROXY protocol on ingress-nginx only. With the Gateway on and `ingress.rootEnabled: false` the platform refuses to render. | Stop the load balancer from sending the header, then follow the [disable path]({{% ref "/docs/next/networking/hairpin-proxy-protocol#disable-path" %}}), which also removes `ouroboros`. If you need the header, do not switch. |
| `publishing.certificates.solver: dns01`, `publishing.certificates.wildcardSecretName`, or an edge-terminated `gateway.className` | The tenant Kubernetes API, the domains a tenant cluster receives with `exposeMethod: Proxied`, SeaweedFS S3 and filer, and BootBox get a route only with HTTP-01 certificates. In the other modes they are not published without ingress-nginx, and nothing reports it. | Do not switch while a tenant uses any of them. |
| `publishing.ingressNameAdmin` | The platform does not create the separate admin Gateway. | Create a Gateway named `cozystack` in that namespace first. |
| `publishing.externalIPs` is empty | The Gateway takes an address from your load balancer, and it is not the one ingress-nginx has. | Plan a DNS change for every hostname. **Not measured.** |

### Application settings that block the switch

Gateway API has no source address allowlist, so charts that would have to drop one refuse to render instead. The release then stops updating until somebody edits it.

```bash
for kind in harbors bootboxes seaweedfses ingresses externaldns; do
  kubectl --context "$CTX" get "$kind.apps.cozystack.io" --all-namespaces --output json
done | jq --raw-output '.items[] | . as $o | (.spec // {}) as $s
  | ( if $o.kind == "Harbor" and ($s.managementWhitelist // []) != [] then "managementWhitelist" else empty end,
      if $o.kind == "BootBox" and $s.whitelistHTTP != false and ($s.whitelist // []) != [] then "whitelist" else empty end,
      if $o.kind == "SeaweedFS" and ($s.filer.whitelist // []) != [] then "filer.whitelist" else empty end,
      if $o.kind == "Ingress" and ($s.whitelist // []) != [] then "whitelist" else empty end,
      if $o.kind == "Ingress" and $s.cloudflareProxy == true then "cloudflareProxy" else empty end,
      if $o.kind == "Ingress" and $s.proxyProtocol == true then "proxyProtocol" else empty end,
      if $o.kind == "ExternalDNS" and $s.policy == "sync" then "policy=sync" else empty end )
  | "\($o.metadata.namespace)\t\($o.kind)/\($o.metadata.name)\t\(.)"'
```

An error that the server has no such resource type means the application is not installed. For each line:

- **An allowlist on Harbor, BootBox or the SeaweedFS filer:** clear it, or keep the tenant on an ingress. Clearing it on Harbor opens the portal and API to every address. Clearing it on BootBox or the filer leaves the service unpublished. A filer list that holds both `0.0.0.0/0` and `::/0` is accepted as it is.
- **`whitelist`, `cloudflareProxy` or `proxyProtocol` on an Ingress:** these are lost with that ingress and have no Gateway counterpart. Nothing refuses to render, so decide before you switch.
- **`policy=sync` on external-dns:** change it to `upsert-only`. external-dns publishes nothing for hostnames on a `ListenerSet`, which is where applications go with HTTP-01 certificates, and with `sync` it may delete the records they have now. The skipping was measured, the deletion was **not measured**.

### Hostnames outside the tenant's domain

With HTTP-01 certificates an application can publish only the tenant's own domain and names under it. Any other hostname makes the release fail.

```bash
kubectl --context "$CTX" get namespaces --output json > namespaces.json
for kind in harbors seaweedfses kuberneteses monitorings bootboxes; do
  kubectl --context "$CTX" get "$kind.apps.cozystack.io" --all-namespaces --output json
done | jq --raw-output --slurpfile ns namespaces.json '
  ($ns[0].items | map({key: .metadata.name, value: (.metadata.labels["namespace.cozystack.io/host"] // "")}) | from_entries) as $domains
  | .items[] | . as $o | (.spec // {}) as $s | $domains[$o.metadata.namespace] as $domain
  | ( $s.host,
      (if $o.kind == "SeaweedFS" and $s.topology != "Client" then $s.filer.grpcHost else empty end),
      ($s.addons.ingressNginx | select((.exposeMethod // "Proxied") == "Proxied") | .hosts[]?) )
  | select(. != null and . != "" and . != $domain and (endswith("." + $domain) | not))
  | "\($o.metadata.namespace)\t\($o.kind)/\($o.metadata.name)\t\(.)\tdomain: \($domain)"'
```

No output means no blockers of this kind.

### Tenants with an ingress of their own

```bash
kubectl --context "$CTX" get tenants.apps.cozystack.io --all-namespaces --output json \
  | jq --raw-output '.items[] | select(.spec.ingress == true) | "\(.metadata.namespace)\t\(.metadata.name)\tgateway=\(.spec.gateway // false)"'
```

The root tenant is always on this list. Any other tenant here inherits the root's Gateway as soon as you turn the platform Gateway on, so **its hostnames move to the root's address in step 2, not when you remove its ingress**. Choose for each one, before step 2:

- **Move to the root's address:** lower the TTL of its DNS records now, and change them in step 2.
- **Keep a separate address:** set `gateway: true` on that tenant first. It gets a Gateway of its own, which needs a load balancer with a free address. The address still differs from the one its ingress has.

**Not measured:** the test cluster had no such tenant.

### Clients inside the cluster

Some components open the *public* hostnames from inside the cluster. The API server is the important one: with OIDC on, it loads the signing keys from `https://keycloak.<domain>`, from the host network. A published name must therefore resolve to an address where the Gateway answers from the nodes as well as from pods.

- **If the name resolves to a public address behind NAT**, the NAT has to send traffic from inside back in (NAT loopback). On the test cluster it did, and all 245 discovery requests from the host and pod networks of the three nodes succeeded.
- **If your NAT does not do that**, resolve the names to the node addresses. The Gateway answered on all of them from both networks. A CoreDNS rewrite is not enough, because it does not reach the host network. Use split DNS in the resolver the nodes use, or a host entry in the node configuration.

This is the same requirement ingress-nginx has without PROXY protocol, so a cluster where OIDC login works today through the same addresses should keep working.

## Step 0. Upgrade the platform version

Follow the [upgrade guide]({{% ref "/docs/next/operations/cluster/upgrade" %}}) with your values unchanged. Publishing stays on ingress-nginx: on the test cluster every Ingress kept its hosts, class and annotations, and three hostnames checked about every 15 seconds answered all 116 times. A shorter interruption would not have been seen.

Continue only when every release is Ready. This prints the ones that are not:

```bash
kubectl --context "$CTX" get helmreleases.helm.toolkit.fluxcd.io --all-namespaces --output json \
  | jq --raw-output '.items[] | select(any(.status.conditions[]?; .type == "Ready" and .status == "True") | not) | "\(.metadata.namespace)/\(.metadata.name)"'
```

## Step 1. Create the root Gateway

```bash
kubectl --context "$CTX" --namespace tenant-root patch tenants.apps.cozystack.io root \
  --type merge --patch '{"spec":{"gateway":true}}'
```

**Why first:** the routes that appear in step 2 need a Gateway to attach to. **Outage: none.** The Gateway appears next to ingress-nginx and does not touch its addresses.

Verify that the Gateway exists. With `publishing.externalIPs` it is normal that it has no address yet.

```bash
kubectl --context "$CTX" --namespace tenant-root get tenantgateways.gateway.cozystack.io,gateways.gateway.networking.k8s.io
```

### Optional: give the dashboard and Keycloak their current certificates

The Gateway keeps these two certificates under new Secret names in `tenant-root`, and Let's Encrypt can issue them only after the Gateway has the address. Copying the current ones lets the Gateway serve them until then. Tenant applications do not need this, because they keep the Secret names their Ingress used.

```bash
seed() {
  host=$1; namespace=$2; secret=$3
  name="cozystack-${host%%.*}-$(printf '%s' "$host" | sha256sum | cut -c1-8)-tls"
  kubectl --context "$CTX" --namespace "$namespace" get secret "$secret" --output json \
    | jq --arg name "$name" '{apiVersion, kind, type, metadata: {name: $name, namespace: "tenant-root"},
        data: {"tls.crt": .data["tls.crt"], "tls.key": .data["tls.key"]}}' \
    | kubectl --context "$CTX" create --filename -
}
seed "dashboard.$DOMAIN" cozy-dashboard dashboard-web-tls
seed "keycloak.$DOMAIN" cozy-keycloak web-tls   # only with OIDC enabled
```

This was measured on one hostname, a bucket UI: it answered 23 seconds before its new certificate arrived, and cert-manager then took the Secret over. For the dashboard and Keycloak it is **not measured**. It saves the certificate wait only, not the minutes the routes need to appear.

## Step 2. Turn the platform Gateway on

**The outage starts here.** Have the command of step 3 ready before you run this one.

```bash
kubectl --context "$CTX" patch packages.cozystack.io cozystack.cozystack-platform --type merge --patch \
  '{"spec":{"components":{"platform":{"values":{"gateway":{"enabled":true},"ingress":{"rootEnabled":false}}}}}}'
```

If the Package comes from a repository or a file, change it there as well.

**Why both values together:** `gateway.enabled` makes the charts replace each Ingress with a route. `ingress.rootEnabled` tells them that the root tenant has no ingress. It must match `spec.ingress` of the root tenant, and nothing checks that for you.

`api.<domain>` goes down first, 5 seconds after the change on the test cluster, because its Ingress is removed at once.

With `publishing.externalIPs`, check that the controller has noticed that ingress-nginx holds the addresses. It took 10 seconds:

```bash
kubectl --context "$CTX" --namespace tenant-root get tenantgateways.gateway.cozystack.io cozystack \
  --output jsonpath='{.status.conditions[?(@.type=="NodeAddressesAssigned")]}{"\n"}'
```

Expect `"status":"False"` with reason `AddressInUse`. If the condition stays missing or has the reason `GatewayClassNotReady`, stop: the Gateway would not take the addresses after step 3. Put the platform values back with the command in item 3 of [Rollback](#rollback).

## Step 3. Remove ingress-nginx

Run this as soon as you see `AddressInUse`. Do not wait for the routes.

```bash
kubectl --context "$CTX" --namespace tenant-root patch tenants.apps.cozystack.io root \
  --type merge --patch '{"spec":{"ingress":false}}'
```

**Why now:** two Services cannot share an address and port, so the Gateway takes the addresses only when ingress-nginx is gone. Until then no HTTP-01 certificate can be issued either, because the challenges still reach ingress-nginx.

**Outage: every hostname is down from here** until its own route and certificate are ready. The addresses moved to the Gateway in about 6 seconds. The rest of the time is Flux upgrading the charts one after another along their dependencies.

| Time after step 2 | What happened on the test cluster |
| --- | --- |
| 5 s | `api` Ingress removed |
| 10 s | `AddressInUse` reported |
| 15 s | Step 3 applied |
| 21 s | ingress-nginx gone, Gateway on the node addresses |
| 3 min 22 s | First HTTPS listener, for the dashboard |
| 3 min 47 s | First HTTPS answer |
| 4 min 15 s | Passthrough listeners present (`api`, `vm-exportproxy`, `cdi-uploadproxy`) |
| 6 min 12 s | Last platform hostname back |
| 7 min 3 s | Every release Ready |

| Hostname | Outage |
| --- | --- |
| `dashboard` | 3 min 36 s |
| `vm-exportproxy` | 4 min 1 s |
| `api` | 4 min 11 s |
| Three bucket UIs | 4 min 6 s, 4 min 26 s, 4 min 36 s |
| `cdi-uploadproxy` | 6 min 1 s |

**Not measured:** how long SeaweedFS S3 and the tenant Kubernetes API are down. They had no route in the tested build. Everything that uses the public S3 name stops with it, including Velero backups and login to the bucket UI. Keycloak was not deployed during the switch. While it is down, OIDC logins to the dashboard and to `kubectl` fail.

Connections to databases published with `external: true` do not pass through ingress-nginx and are not affected.

## Step 4. Verify

1. **The addresses.** The command of step 2 now shows `"status":"True"`. The Gateway lists them:

   ```bash
   kubectl --context "$CTX" --namespace tenant-root get gateways.gateway.networking.k8s.io cozystack \
     --output jsonpath='{.status.addresses}{"\n"}'
   ```

2. **The releases.** The command of step 0 prints nothing.

3. **Certificates.** Every line has to say `True`. Each certificate took 22 to 25 seconds once its listener existed, and 42 seconds for Keycloak on a later run. While a challenge is open, about 20 seconds, the hostname answers 404 on port 80.

   ```bash
   kubectl --context "$CTX" get certificates.cert-manager.io --all-namespaces
   ```

4. **Routes.** Look at the parents of any hostname that does not answer. `Accepted` has to be `True`.

   ```bash
   kubectl --context "$CTX" get httproutes.gateway.networking.k8s.io,tlsroutes.gateway.networking.k8s.io --all-namespaces --output json \
     | jq --raw-output '.items[] | . as $r | .status.parents[]? | .conditions[] | select(.type == "Accepted" and .status != "True")
         | "\($r.metadata.namespace)/\($r.metadata.name)\t\(.reason)\t\(.message)"'
   ```

   Ignore `ResolvedRefs=False` with reason `InvalidRouteKinds` on the listeners of the Gateway. The controller causes it on purpose, and traffic is not affected.

5. **Every hostname from outside**, compared with `ingresses-before.txt`. A TLS reset means that nothing serves the name.

   ```bash
   curl --silent --show-error --output /dev/null --write-out '%{http_code} %{ssl_verify_result}\n' "https://dashboard.$DOMAIN/"
   ```

6. **Leftover Ingresses.** One that still exists belongs to something without a route, so its hostname is down.

   ```bash
   kubectl --context "$CTX" get ingresses.networking.k8s.io --all-namespaces
   ```

7. **OIDC, if enabled.** Log in to the dashboard, and run `kubectl` with an OIDC kubeconfig. The API server retries discovery every 10 seconds and recovered without a restart when OIDC was turned on.

8. **`api.<domain>`.** Check which Service the route uses:

   ```bash
   kubectl --context "$CTX" --namespace default get tlsroutes.gateway.networking.k8s.io kubernetes-api \
     --output jsonpath='{.spec.rules[*].backendRefs}{"\n"}'
   ```

   It should be `kubernetes-api-proxy`. See [API server through the Gateway](#api-server-through-the-gateway).

## Step 5. Move the tenants that have their own ingress

**Not measured.** Do them one at a time. Their applications already publish through a Gateway since step 2, so what is left is the old controller:

1. Check that the tenant's DNS records point to the Gateway its applications use, and that they answer there.
2. Set `ingress: false` on the tenant.

## Step 6. Clean up, once you will not roll back

These objects stay behind. They do no harm, and the Secrets make a rollback quicker, so leave them until you are sure.

- Certificate Secrets that only an Ingress used: `dashboard-web-tls` in `cozy-dashboard`, `web-tls` in `cozy-keycloak`. **Do not delete the Secrets of tenant applications**, such as `<bucket>-ui-tls` or `<name>-s3-ingress-tls`: the Gateway serves those.
- `root-ingress-admission` and `root-ingress-root-cert` in `tenant-root`.

The `cozystack.ingress-application` package and the `allow-to-ingress` network policies also stay. That is expected: a tenant may still ask for an ingress of its own.

## Certificates

| Certificate | After the switch |
| --- | --- |
| Dashboard, Keycloak | New Secret in `tenant-root`, named `cozystack-<first label>-<first 8 hex digits of sha256(hostname)>-tls` |
| Harbor, bucket UI, Grafana, Alerta, BootBox, SeaweedFS S3 | Same Secret as with the Ingress, issued again by another issuer. The old certificate is served until then (**not measured**) |
| `api`, `vm-exportproxy`, `cdi-uploadproxy`, tenant Kubernetes API | Not issued by the platform's ACME issuer. The service presents its own, as before |

**Do not switch back and forth.** Every switch issues every certificate again, and Let's Encrypt [limits](https://letsencrypt.org/docs/rate-limits/) how many it issues for the same name in a week. For a rehearsal use the staging issuer.

## Rollback

**Not measured: nobody has rolled back a switched cluster.** The order follows from how addresses are assigned. Expect an outage of the same kind as the switch.

1. Remove the Gateway, so that it lets go of the addresses. If ingress-nginx starts while the Gateway still has them, one of the two Services does not work.

   ```bash
   kubectl --context "$CTX" --namespace tenant-root patch tenants.apps.cozystack.io root \
     --type merge --patch '{"spec":{"gateway":false}}'
   ```

2. Wait until this no longer lists `cilium-gateway-cozystack`:

   ```bash
   kubectl --context "$CTX" --namespace tenant-root get services
   ```

3. Put the platform values back:

   ```bash
   kubectl --context "$CTX" patch packages.cozystack.io cozystack.cozystack-platform --type merge --patch \
     '{"spec":{"components":{"platform":{"values":{"gateway":{"enabled":false},"ingress":{"rootEnabled":true}}}}}}'
   ```

4. Start ingress-nginx:

   ```bash
   kubectl --context "$CTX" --namespace tenant-root patch tenants.apps.cozystack.io root \
     --type merge --patch '{"spec":{"ingress":true}}'
   ```

## Installing a new cluster without ingress-nginx

**Not measured:** the test cluster was installed with ingress-nginx and switched. The settings are the same, without the order:

| Object | Setting |
| --- | --- |
| Platform Package | `gateway.enabled: true` |
| Platform Package | `ingress.rootEnabled: false` |
| Platform Package | `publishing.externalIPs`, or a load balancer with free addresses |
| `Tenant/root` | `gateway: true` |
| `Tenant/root` | `ingress: false`, which is the default |

The `cozystack.ingress-application` package may then be listed in `bundles.disabledPackages`, if no tenant is going to ask for an ingress.

## Known gaps

### Long-lived and large requests

- **A silent HTTP stream is closed after 300 seconds.** This is Envoy's stream idle timeout. It applies to hostnames where the Gateway terminates TLS, such as the dashboard, and no route setting changes it. TLS passthrough is not affected: through `api.<domain>`, an idle watch held for 15 minutes and a silent `kubectl exec` for 12.
- **Request size limits are gone.** ingress-nginx refused a single S3 `PUT` over 5 GB. Gateway API has no such limit, so nothing enforces it.
- **Redirects from HTTP to HTTPS changed** from status 308 to 301, and name the port: `https://<host>:443/`.

### Client addresses

The published service does not see the client's address. PostgreSQL and MariaDB published through the Gateway saw internal addresses only, so address rules inside such a service cannot work.

### DNS records

external-dns skips every route attached to a `ListenerSet`, and says so only in its debug log. With HTTP-01 certificates this covers all tenant applications and everything published with an [endpoint attachment]({{% ref "/docs/next/networking/endpoint-attachments" %}}) on the Gateway. Create those records by hand or use a wildcard. For the routes it does handle, it writes the addresses of the Gateway, which behind NAT are the private ones.

### Virtual machine exports

Downloads through `vm-exportproxy.<domain>` have a route, but the external links in the status of a `VirtualMachineExport` stay empty: KubeVirt fills them from an Ingress or an OpenShift Route only. Build the URL by hand. **Not measured.**

### SeaweedFS S3 certificate authority

The Gateway checks the certificate of the S3 service against a copy of its CA in the ConfigMap `<name>-s3-ca`. The copy is refreshed only when the SeaweedFS release is upgraded. If the CA gets a new key, for example because its Secret was deleted, S3 on the Gateway fails until the next upgrade. **Not measured.**

### Ports on the shared Gateway

Publishing a database through the Gateway may open a new port on it. All tenants that inherit the Gateway share its ports.

- **Opening or closing a port disturbs new connections to every hostname.** When the list of ports changes, each node refuses new connections for 43 to 259 ms. When the first port besides 80 and 443 opens, or the last one closes, some connections are also reset. In a test that opened and closed one port eight times, 46 of 1504 requests failed. Connections that were already open survived. Another hostname on an open port disturbs nothing.
- **A TCP port belongs to one tenant.** Plain TCP carries no hostname, so an attachment with `protocol: TCP` takes its port from every other tenant. While one tenant holds TCP 5432, nobody can publish PostgreSQL by hostname on that port. It also works the other way: while a hostname is published on 5432, a TCP attachment there is refused.

### API server through the Gateway

On clusters with Kube-OVN, the Gateway cannot reach an API server that runs on the same node as the Envoy that took the connection. With three control-plane nodes, about one connection in three to `api.<domain>` timed out. The platform puts a small proxy, `kubernetes-api-proxy`, between them, and with it 0 of 390 requests failed.

- When the proxy is first installed, `api.<domain>` is down until its first pod is ready. That took 8 seconds.
- When a proxy pod stops, on an update or a node drain, watches, `kubectl exec` and `kubectl logs --follow` that go through it end.
- Any other route of yours to a service on the host network should have the same problem. **Not measured.**

Kubeconfigs that use `api.<domain>:6443` do not pass through the Gateway.
