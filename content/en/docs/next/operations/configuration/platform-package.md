---
title: "Platform Package Reference"
linkTitle: "Platform Package"
description: "Reference for the Cozystack Platform Package, which defines key configuration values for a Cozystack installation and operations."
weight: 10
aliases:
  - /docs/next/install/cozystack/configmap
  - /docs/next/operations/configuration/configmap
---

This page explains the role of the Cozystack Platform Package and provides a full reference for its values.

Cozystack's main configuration is defined by a `Package` custom resource.
This Package includes the [Cozystack variant]({{% ref "/docs/next/operations/configuration/variants" %}}) and [component settings]({{% ref "/docs/next/operations/configuration/components" %}}),
key network settings, exposed services, and other options.


## Example

Here's an example of configuration for installing Cozystack with variant `isp-full`, with root host "example.org",
and Cozystack Dashboard and API exposed and available to users:

```yaml
apiVersion: cozystack.io/v1alpha1
kind: Package
metadata:
  name: cozystack.cozystack-platform
spec:
  variant: isp-full
  components:
    platform:
      values:
        publishing:
          host: "example.org"
          apiServerEndpoint: "https://api.example.org:443"
          exposedServices:
            - dashboard
            - api
        networking:
          podCIDR: "10.244.0.0/16"
          podGateway: "10.244.0.1"
          serviceCIDR: "10.96.0.0/16"
          joinCIDR: "100.64.0.0/16"
```


## Reference

### Package-level fields

| Field | Description |
| --- | --- |
| `spec.variant` | Variant to use for installation (e.g., `isp-full`, `isp-full-generic`, `isp-hosted`, `isp-slim`, `isp-slim-generic`, `isp-hosted-slim`). |

### Platform values (`spec.components.platform.values.*`)

#### Publishing

| Value | Default | Description |
| --- | --- | --- |
| `publishing.host` | `"example.org"` | The main domain for all services created under Cozystack, such as the dashboard, Grafana, Keycloak, etc. |
| `publishing.apiServerEndpoint` | `""` | Used for generating kubeconfig files for your users. It is recommended to use a routable FQDN or IP address instead of local-only addresses. Example: `"https://api.example.org"`. |
| `publishing.exposedServices` | `[api, dashboard, vm-exportproxy, cdi-uploadproxy]` | List of services to expose. Possible values: `api`, `dashboard`, `cdi-uploadproxy`, `vm-exportproxy`. |
| `publishing.ingressName` | `"tenant-root"` | Ingress controller to use for exposing services. |
| `publishing.externalIPs` | `[]` | List of external IPs used for the specified ingress controller. If not specified, a LoadBalancer service is used by default. |
| `publishing.loadBalancerClass` | `""` | Native `loadBalancerClass` for the host ingress. When `publishing.externalIPs` is empty the host ingress publishes its Service as `type: LoadBalancer`; this is the `loadBalancerClass` of the LoadBalancer controller that should handle it. The admin provisions the matching address pool or announcer out of band (a MetalLB `IPAddressPool`, a Cilium LB-IPAM pool, a cloud LB). Empty (the default) lets the cluster's default LoadBalancer controller claim the Service. `spec.loadBalancerClass` is immutable: on a cluster whose host ingress Service already exists as `type: LoadBalancer`, setting, changing or clearing this value requires recreating that Service once. Until then the `ingress` HelmRelease in the host ingress namespace fails to reconcile, and its error carries the exact `kubectl delete service` command. With a non-empty `publishing.externalIPs` the host ingress Service stays `ClusterIP` and this value is ignored without an error. This is the migration path off `Service.spec.externalIPs`, deprecated in Kubernetes v1.36 (KEP-5707). The removal is phased: the `AllowServiceExternalIPs` feature gate ships enabled in v1.36, then defaults to **false** (KEP target: v1.40), at which point kube-proxy stops programming rules for the field — the API still accepts it, so the Service looks healthy while no traffic arrives. Later phases lock the gate off and strip kube-proxy's support outright, and finally drop the gate and the `DenyServiceExternalIPs` admission controller. The KEP gives those later releases as approximate and the v1.36 announcement commits only to "a future minor release", so treat the default flipping to false as the deadline and move the host ingress off `publishing.externalIPs` **before** that upgrade rather than planning against a specific version. |
| `publishing.ingressNameAdmin` | `""` | Name of a **separate** admin ingress that system components attach their admin routes to (currently only Keycloak) — for example one bound to a private IP and unreachable from the internet. On the Gateway path the value is a namespace (of a `Gateway` named `cozystack`); on the ingress-nginx path it is an `ingressClassName`. The two coincide because Cozystack names each ingressClass after its tenant namespace. Empty (the default) keeps admin endpoints on `publishing.ingressName`. Two caveats: Cozystack does **not** create the admin Gateway — provision it out of band first, or the admin routes attach to nothing; and the admin routes render only when Keycloak's `ingress.adminHost` is set, so setting this key alone is a no-op. |
| `publishing.certificates.solver` | `"http01"` | ACME challenge solver type for default letsencrypt issuer. Possible values: `http01`, `dns01`. |
| `publishing.certificates.issuerName` | `"letsencrypt-prod"` | `ClusterIssuer` name for TLS certificates used in system Helm releases. |
| `publishing.certificates.wildcard` | `false` | Opt-in shared wildcard certificate on the default ingress-nginx path (`gateway.enabled=false`). When `true` with `solver=dns01` and no `publishing.certificates.wildcardSecretName`, the platform issues one `*.<root-host>` + `<root-host>` `Certificate` via the DNS-01 `ClusterIssuer` and serves it as the ingress controller's default SSL certificate, so system services stop minting a per-host ACME certificate each — avoiding Let's Encrypt rate limits at scale, at parity with the Gateway API path. Ignored on `http01` (cannot issue wildcards) and when `gateway.enabled=true` (the `TenantGateway` controller issues the wildcard there). Enabling it feeds the issued Secret name into the same cluster values channel as `publishing.certificates.wildcardSecretName`, so it carries the same child-tenant hazard and the same open bug ([cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)): every tenant's system ingresses drop their per-host ACME certificate cluster-wide, but the wildcard is served only by the publishing controller. A child tenant running its own ingress controller (`ingress: true`) is then left with no certificate and serves ingress-nginx's built-in self-signed one; an inheriting child on the shared controller instead gets a hostname mismatch, because a single-label `*.<root-host>` wildcard does not cover a nested `<service>.<tenant>.<root-host>` host or a custom `ingress.host` on another domain. Only enable it when every exposed host is covered and no child tenant runs its own ingress controller. Off by default so a `dns01` cluster is never switched silently on upgrade. |
| `publishing.certificates.wildcardSecretName` | `""` | Operator-provided wildcard TLS Secret. When set, platform services and the root tenant's ingress/Gateway serve this pre-existing Secret instead of minting per-host ACME certificates (only the NAME travels the values channel — never the key material), and this value takes precedence over `publishing.certificates.wildcard`. A `GatewayClass` listed in `gateway.edgeTerminatedClasses` outranks both: that tenant's Gateway serves no Secret at all. The Secret must exist in the publishing namespace (`tenant-root` by default), hold valid PEM under `tls.crt` / `tls.key` (created as `kubernetes.io/tls`, though only the material is validated), and cover the served hosts. **Scoped to the root tenant but not enforced** — the name reaches every tenant, so a child running its own ingress controller can be left serving a self-signed certificate ([cozystack/cozystack#3296](https://github.com/cozystack/cozystack/issues/3296)). See [Gateway API → Certificates]({{% ref "/docs/next/networking/gateway-api#certificates" %}}) for the full behaviour and the three child-tenant cases. Leave empty to keep ACME issuance. |
| `publishing.certificates.dns01.provider` | `"cloudflare"` | DNS-01 provider when `solver=dns01`. Possible values: `cloudflare`, `route53`, `digitalocean`, `rfc2136`. Both the per-tenant Issuer (rendered by `cozystack-controller` from the `TenantGateway` CR) and the cluster-wide `letsencrypt-prod` / `letsencrypt-stage` `ClusterIssuer`s used by the legacy ingress flow read this. |
| `publishing.certificates.dns01.cloudflare.secretName` | `"cloudflare-api-token-secret"` | Secret name holding a Cloudflare API token with `Zone:Read` + `Zone:DNS:Edit` on the apex zone. |
| `publishing.certificates.dns01.cloudflare.secretKey` | `"api-token"` | Key inside the Secret holding the API token. |
| `publishing.certificates.dns01.route53.region` | `""` | AWS region of the Route53 hosted zone. Required when `provider=route53`. |
| `publishing.certificates.dns01.route53.accessKeyID` | `""` | IAM access key ID. Optional when running with IRSA / instance profile. |
| `publishing.certificates.dns01.route53.secretName` | `""` | Secret name holding the IAM secret access key. Optional when running with IRSA / instance profile. |
| `publishing.certificates.dns01.route53.secretKey` | `"secret-access-key"` | Key inside the Route53 Secret holding the secret access key. |
| `publishing.certificates.dns01.digitalocean.secretName` | `"digitalocean-api-token-secret"` | Secret name holding a DigitalOcean API token with write access to the apex domain. |
| `publishing.certificates.dns01.digitalocean.secretKey` | `"access-token"` | Key inside the Secret holding the DigitalOcean token. |
| `publishing.certificates.dns01.rfc2136.nameserver` | `""` | `host:port` of the authoritative nameserver accepting RFC 2136 dynamic updates. Required when `provider=rfc2136`. |
| `publishing.certificates.dns01.rfc2136.tsigKeyName` | `""` | TSIG key name authorising the dynamic updates. Required when `provider=rfc2136`. |
| `publishing.certificates.dns01.rfc2136.tsigAlgorithm` | `"HMACSHA256"` | TSIG HMAC algorithm. |
| `publishing.certificates.dns01.rfc2136.secretName` | `""` | Secret name holding the TSIG key material. Required when `provider=rfc2136`. |
| `publishing.certificates.dns01.rfc2136.secretKey` | `"tsig-secret-key"` | Key inside the Secret holding the TSIG key. |
| `publishing.serviceDomain` | `""` | DNS suffix the dashboard appends to the name of a LoadBalancer Service on the application **Services** tab, shown under the external IP as `<service-name>.<serviceDomain>` (for example `demo-external-write.svc.example.org` for a postgres release named `demo`). Display-only: nothing in the platform creates DNS records for it. Set it only when your DNS already resolves exactly that name to the Service's LoadBalancer IP, for example external-dns with a matching fqdn template. A CoreDNS `k8s_external` zone does not fit: it answers `<service>.<namespace>.<zone>`, which this suffix cannot express. This is not the `<release>.<tenant host>` name the app charts put into their certificates, so a TLS client may see a SAN mismatch unless DNS and certificates are aligned by the operator. The suffix is cluster-wide, so two tenants with a release of the same name get the same hostname. Empty (the default) shows no hostname. |
| `publishing.proxyProtocol` | `false` | Enables PROXY-protocol on the host ingress-nginx and auto-deploys [ouroboros]({{% ref "/docs/next/networking/hairpin-proxy-protocol" %}}) to fix the resulting hairpin-NAT problem. The upstream L4 LB in front of ingress-nginx must already be injecting PROXY-v1 headers before this flag flips on; see the linked page for verification recipes and the disable path. |
| `publishing.proxyProtocolAcknowledgeUnclean` | `false` | Acknowledgement gate for the `helm.sh/resource-policy: keep` asymmetry on the host disable path. Flipping `publishing.proxyProtocol` from `true` back to `false` stops emitting the `cozystack.ouroboros` Package CR but does not uninstall the existing one — the platform render fails until either the Package CR is deleted (which triggers the chart's pre-delete cleanup hook) or this flag is set to `true` to confirm the operator has handled the asymmetry. See [hairpin-proxy-protocol → Disable path]({{% ref "/docs/next/networking/hairpin-proxy-protocol#disable-path" %}}) for the full sequence. |

`publishing.exposure` is not listed above on purpose: the key existed in v1.4 only and was removed before v1.5 shipped. It still works on a v1.4 cluster, but has no effect from v1.5 onward — an empty `publishing.externalIPs` now yields the `LoadBalancer` Service on its own, and from v1.6 `publishing.loadBalancerClass` picks the controller that serves it. Drop the key when upgrading from v1.4 — and check what the host ingress Service becomes. A v1.4 cluster running `publishing.exposure: loadBalancer` had a `LoadBalancer` Service with `externalTrafficPolicy: Local`; from v1.5 the key is ignored, so a cluster with `publishing.externalIPs` set silently falls back to a `ClusterIP` Service with `externalTrafficPolicy: Cluster` and stops preserving client source IPs.

#### Networking

| Value | Default | Description |
| --- | --- | --- |
| `networking.clusterDomain` | `"cozy.local"` | Internal cluster domain name. |
| `networking.podCIDR` | `"10.244.0.0/16"` | The pod subnet used by Pods to assign IPs. Used by Kube-OVN only: ignored on `isp-hosted` and the slim variants. On the Kube-OVN variants its last /21 is reserved for the router and Gateway API Ingress addresses of Cilium and Kube-OVN does not hand it out, so it needs a prefix of /20 or shorter. Each node takes a /29 of that /21, which caps these variants at 256 nodes. The cozyplane networking variant also reads it, as the pod supernet it masquerades and keeps VPCs out of; the /20 limit does not apply there. |
| `networking.podGateway` | `"10.244.0.1"` | The gateway address for the pod subnet. Kube-OVN only. |
| `networking.serviceCIDR` | `"10.96.0.0/16"` | The service subnet used by Services to assign IPs. Read by Kube-OVN and by the cozyplane networking variant, which keeps VPCs out of it. |
| `networking.clusterDNS` | `""` | Cluster DNS ClusterIP, used only by the cozyplane networking variant: it is the one cluster-internal address a VPC can reach. Empty derives it from `networking.serviceCIDR` as the network address plus 10, the kubeadm convention. A `serviceCIDR` that is not IPv4 cannot be derived from, so set this explicitly there. |
| `networking.joinCIDR` | `"100.64.0.0/16"` | The `join` subnet for network communication between the Node and Pod. Follow the [kube-ovn] documentation to learn more. Kube-OVN only. |
| `networking.kubeovn.MASTER_NODES` | `""` | Comma-separated list of KubeOVN master node IPs. By default, KubeOVN uses `lookup` to find control-plane nodes by label `node-role.kubernetes.io/control-plane`. On fresh clusters, lookup may return empty results. Set this to override. |
| `networking.kubeovn.SET_GENEVE_TX_OFF` | `false` | Makes kube-ovn-cni turn TX checksum offload off on the Kube-OVN Geneve tunnel device when it starts. The kernel then also turns off TSO for TCP across the overlay. Kube-OVN did this by default before v1.17, citing packet loss. Set it only if Geneve traffic loses packets with offload on. A node whose tunnel device appears after kube-ovn-cni started, such as the only node of a cluster before a second node joins, keeps offload on until kube-ovn-cni restarts there. With `false`, kube-ovn-cni turns TX checksum back on at every start, so switching back needs no reboot, and a TX checksum change made by hand with `ethtool` does not survive a kube-ovn-cni restart. Changing it rolls out the kube-ovn-cni DaemonSet. Accepted spellings are `true`/`yes`/`on`/`1` and `false`/`no`/`off`/`0`. Any other value fails the platform render on the full and slim variants. The hosted variants and the cozyplane networking variant do not read it. Kube-OVN only. |
| `networking.encryption.enabled` | `false` | Opt-in encryption of pod-to-pod traffic that crosses nodes, at the network layer and whether or not the workload speaks TLS. On `isp-full` and `isp-full-generic`, where Kube-OVN owns the datapath, it turns on Kube-OVN IPsec for the Geneve overlay; Kube-OVN provisions the IPsec CA and the per-node certificates itself through the Kubernetes CSR API, so no cert-manager setup is needed. `isp-slim` and `isp-slim-generic` refuse it and fail the platform render, because their Cilium-only datapath has no encryption wiring yet. On `isp-hosted` and `isp-hosted-slim`, where Cozystack does not manage the CNI, it has no effect. Traffic between pods on the same node is not tunneled and stays unencrypted. The ESP overhead lowers the effective MTU, so east-west throughput drops and latency rises, most for high-bandwidth flows. Turning it on for an existing cluster rolls out the CNI components. It complements TLS on exposed endpoints and does not replace it: no external client and no tenant certificate is involved. |
| `networking.loadBalancer.forwardsToNodePorts` | unset | Whether the load balancer serving Services without a `loadBalancerClass` reaches them through their node ports, as RobotLB does, instead of delivering traffic to the Service address, as MetalLB does. Unset, it counts as `true` when the `bundles` settings deploy `cozystack.hetzner-robotlb` and not `cozystack.metallb`. It follows those settings, not what runs: a balancer package dropped from `bundles` keeps its release running, yet counts as gone. Among the applications only the virtual machine reads it: where it is `true`, an external VM gets a plain Service with node ports, and `externalMethod: WholeIP` and an empty `externalPorts` are refused, see [External access to virtual machines]({{% ref "/docs/next/install/providers/hetzner#external-access-to-virtual-machines" %}}). Set `true` for a node-port balancer the platform does not deploy, and `false` when a load balancer the platform does not know about delivers Service addresses to cozy-proxy next to RobotLB, for example a MetalLB you installed yourself. It is one switch for the whole cluster and does not tell balancers apart by class. An explicit value also decides whether EndpointAttachment Services get node ports; unset, they get them wherever the `bundles` settings deploy `cozystack.hetzner-robotlb`. Accepted spellings are `true`/`yes`/`on`/`1` and `false`/`no`/`off`/`0`. |
| `networking.stageCniPlugins` | unset (on when Multus is installed) | When the Multus package is installed, stages reference CNI plugins (`bridge`, `macvlan`, `ipvlan` and others) from its image into `/opt/cni/bin` on each node. Set `false` if another tool manages that directory. Accepted spellings are `true`/`yes`/`on`/`1` and `false`/`no`/`off`/`0`. Plugins are rewritten whenever the Multus pod is recreated. See the variant and validation scope below. |
| `networking.multus.resources` | unset | When the Multus package is installed, merges resources for its `kube-multus` container over the chart defaults: requests of `100m` CPU and `100Mi` memory, a `4Gi` memory limit and no CPU limit. Unset keeps those defaults. The Multus chart requires a memory limit and a memory request. See the variant and validation scope below. |

Multus is installed by default on `isp-full` and `isp-full-generic`, unless `bundles.disabledPackages` includes `cozystack.multus`. On `isp-slim` and `isp-slim-generic`, it must also be listed in `bundles.enabledPackages`. It is not installed on hosted variants or with cozyplane networking. In the full/slim branches that support Multus, invalid `networking.stageCniPlugins` spellings or a non-map `networking.multus.resources` fail the platform render even if the package is disabled: values are validated before package enablement is checked. Hosted and cozyplane branches do not evaluate these settings.

#### Bundles

| Value | Default | Description |
| --- | --- | --- |
| `bundles.system.enabled` | `false` | Enable the system bundle. Managed by the operator based on `spec.variant`. |
| `bundles.system.variant` | `"isp-full"` | System bundle variant. Options: `isp-full`, `isp-full-generic`, `isp-hosted`, `isp-slim`, `isp-slim-generic`, `isp-hosted-slim`. Managed by the operator based on `spec.variant`. |
| `bundles.system.networkingVariant` | `"kubeovn-cilium"` | CNI of the `isp-full` variant. `kubeovn-cilium` runs Kube-OVN with Cilium. `cozyplane` is **experimental** and replaces Kube-OVN, Cilium and kube-proxy with the cozyplane eBPF CNI; see [Variants → Networking variant]({{% ref "/docs/next/operations/configuration/variants#networking-variant" %}}). Any value other than `kubeovn-cilium` on a variant other than `isp-full` fails the platform render. |
| `bundles.iaas.enabled` | `false` | Enable the IaaS bundle. Managed by the operator based on `spec.variant`. |
| `bundles.paas.enabled` | `false` | Enable the PaaS bundle. Managed by the operator based on `spec.variant`. |
| `bundles.naas.enabled` | `false` | Enable the NaaS bundle. Managed by the operator based on `spec.variant`. |
| `bundles.enabledPackages` | `[]` | List of optional bundle components to include in the installation. Read more in ["How to enable and disable bundle components"][enable-disable]. |
| `bundles.disabledPackages` | `[]` | List of bundle components to exclude from the installation. Read more in ["How to enable and disable bundle components"][enable-disable]. |

#### Authentication

| Value | Default | Description |
| --- | --- | --- |
| `authentication.oidc.enabled` | `false` | Enable [OIDC][oidc] feature in Cozystack. |
| `authentication.oidc.insecureSkipVerify` | `false` | Skip TLS certificate verification for the OIDC provider. |
| `authentication.oidc.keycloakExtraRedirectUri` | `""` | Additional redirect URI for Keycloak OIDC client. |
| `authentication.oidc.realmName` | `"cozy"` | Name of the Keycloak realm that holds the Cozystack clients and the cluster-admin roles. `keycloak-configure` creates the realm under this name, and the dashboard, linstor-gui, the generated kubeconfig and the derived `keycloakInternalUrl` point at `/realms/<realmName>`. The OIDC issuer of the management cluster's API server is configured outside this Package, through the talm `oidcIssuerUrl`, and must name the same realm, or the tokens issued here are rejected. The value must be a quoted string of letters, digits, `.`, `_` and `-` that starts with a letter or digit, and `master` is refused because that realm holds the Keycloak super-admin; any other value fails the platform render. Set it at install time. Changing it on a running cluster does not rename the realm: a new, empty realm is created under the new name and every account, session and client in the old one is left behind. |
| `authentication.oidc.keycloakInternalUrl` | `null` | Internal URL for backend-to-backend requests to Keycloak. The dashboard's oauth2-proxy skips OIDC discovery and sends token, JWKS, userinfo and logout requests to this URL, while browser redirects keep the external URL. Left unset, it is derived from `realmName` as `http://keycloak-http.cozy-keycloak.svc:8080/realms/<realmName>`. An empty string `""` restores full OIDC discovery against the external issuer. Any other value is used as is, so an explicit URL has to name the same realm as `realmName`. |

#### Gateway

Platform-wide Gateway API integration. The actual per-tenant Gateway is materialised only for tenants that explicitly opt in via `tenant.spec.gateway: true` (typically `tenant-root` plus any tenant that needs its own LB IP, custom apex, or separate ACME account). Every other tenant in the tree publishes through the Gateway of the nearest ancestor that owns one — same shape as `_namespace.ingress` inheritance. See the [Gateway API guide]({{% ref "/docs/next/networking/gateway-api" %}}) for the full architecture and migration path.

| Value | Default | Description |
| --- | --- | --- |
| `gateway.enabled` | `false` | Enable Gateway API support across the platform. When `true`, cert-manager `ClusterIssuer`s use an `http01.gatewayHTTPRoute` solver attached to the publishing tenant's Gateway, and exposed services (`dashboard`, `keycloak`, `grafana`, `alerta`, `harbor`, `bucket`, `cozystack-api`, `vm-exportproxy`, `cdi-uploadproxy`) render `HTTPRoute`/`TLSRoute` instead of `Ingress`. Materialising the actual per-tenant Gateway still requires an owning tenant to set `tenant.spec.gateway: true`. |
| `gateway.http2` | `true` | Advertise HTTP/2 via TLS ALPN (`h2`, then `http/1.1`) on every Gateway API listener served by the bundled Cilium dataplane. Browsers negotiate HTTP/2 exclusively through ALPN, so with this off every client silently falls back to HTTP/1.1 — the pre-Gateway ingress-nginx path advertised `h2` out of the box, hence on by default. Affects only the client↔gateway hop: gateway↔backend connections stay HTTP/1.1 unless a `Service` opts in per [GEP-1911](https://gateway-api.sigs.k8s.io/geps/gep-1911/) by declaring `appProtocol: kubernetes.io/h2c` on its port (that backend-protocol support is switched on together with ALPN). Maps to Cilium's cluster-wide `enable-gateway-api-alpn` agent setting, so it covers the root and all tenant Gateways at once, with no per-Gateway granularity; only effective on bundles where Cozystack manages Cilium (`isp-full`, `isp-full-generic`, `isp-slim`, `isp-slim-generic`). Flipping it re-rolls the `cilium` DaemonSet on the next platform upgrade, the same disruption profile as any other Cilium config change. |
| `gateway.className` | `"cilium"` | The `GatewayClass` every tenant Gateway uses unless the tenant names another one via `tenant.spec.gatewayClass`. Nothing checks the name against the classes the cluster has installed — a name no controller claims produces a `Gateway` that is created but never programmed, surfacing as `Ready=False` with reason `GatewayNotAccepted` on the `TenantGateway`. Changing it while a tenant pins the outgoing name fails that tenant's gateway release, because the set a tenant may name is built from the *current* default; add the outgoing class to `gateway.tenantSelectableClasses` first. |
| `gateway.tenantSelectableClasses` | `[]` | Additional `GatewayClass` names a tenant may select for its own Gateway with `tenant.spec.gatewayClass`. The set a tenant may name is this list plus the current `gateway.className`, so a tenant may always name the default explicitly; anything else fails that tenant's own gateway release at render time, naming the class and the allowed set, and reaches no other tenant. Empty means no tenant can pick anything but the default. The allowlist exists because `Tenant` is tenant-writable while a `GatewayClass` is cluster-scoped. |
| `gateway.edgeTerminatedClasses` | `[]` | `GatewayClass` names whose provider terminates TLS upstream of the Gateway. Membership here is the only thing that puts a tenant into `edge` cert mode, which renders port-80 listeners only and issues no `Issuer` and no `Certificate`; it wins over `publishing.certificates.wildcardSecretName` and over the solver. Nothing verifies the assertion — listing a class whose provider does *not* terminate TLS makes its Gateways serve every application hostname over plain HTTP, with no redirect and no certificate. Setting `gateway.className` to a class in this list also puts the publishing tenant on it, which unpublishes whichever of the TLS-passthrough endpoints (Kubernetes API, VM export, CDI upload) are published at all — each renders its `TLSRoute` only when `gateway.enabled` is on and its name is in `publishing.exposedServices`. Nothing fails at render time and nothing reports it: the controller writes no route conditions in this mode and removes none, so an orphaned `TLSRoute` can still show the `Accepted=True` it was given under the previous mode. |
| `gateway.attachedNamespaces` | (see below) | Namespaces whose `HTTPRoute` / `TLSRoute` resources should publish through the owning tenant Gateway. The controller patches `namespace.cozystack.io/gateway = <owner>` onto each listed namespace so its routes pass the HTTPS and TLS-passthrough listeners' `allowedRoutes` label selector. The port-80 HTTP listener uses a separate, narrower whitelist (`<owner-tenant-ns>` and `cozy-cert-manager` only) and does NOT admit routes from `attachedNamespaces` — except on an edge-terminated class, which renders no HTTPS or passthrough listeners and gives its port-80 listeners the same wide selector, so routes from `attachedNamespaces` do bind them. The publishing tenant's own namespace and descendants are admitted via the same label written by the tenant chart. Tenant namespaces (`tenant-*`) may be listed too — they simply pick up the gateway-attach label alongside the `cozy-*` system namespaces. The `default` namespace is included by default because the Kubernetes API `TLSRoute` lives next to the `kubernetes` Service in `default`. |

Default `gateway.attachedNamespaces`:

```yaml
gateway:
  attachedNamespaces:
    - cozy-cert-manager
    - cozy-dashboard
    - cozy-keycloak
    - cozy-system
    - cozy-harbor
    - cozy-bucket
    - cozy-kubevirt
    - cozy-kubevirt-cdi
    - cozy-monitoring
    - cozy-linstor-gui
    - default
```

#### Scheduling

| Value | Default | Description |
| --- | --- | --- |
| `scheduling.globalAppTopologySpreadConstraints` | `""` | Global pod topology spread constraints applied to all managed applications. |

#### Ingress

| Value | Default | Description |
| --- | --- | --- |
| `ingress.rootEnabled` | `true` | Whether the root tenant runs its own ingress-nginx, that is, whether `Tenant/root` has `spec.ingress: true`. When `true`, applications in `tenant-root`, and every tenant that inherits its ingress from the root, are told their ingress lives in `tenant-root`: they render `Ingress` objects with the `tenant-root` class, and SeaweedFS in `tenant-root` waits for `ingress-nginx-system` before it starts. When `false`, they are told there is no ingress: SeaweedFS starts without waiting, its S3 `Ingress`, Grafana's `Ingress` and the proxied ingress-nginx addon `Ingress` of a tenant Kubernetes cluster are not created, and the remaining `Ingress` objects are created without a class. Nothing sets `spec.ingress` on the root Tenant from this value: set it to match the root Tenant. With `true` while the root tenant has ingress disabled, SeaweedFS in `tenant-root` waits for an ingress-nginx that never comes up. This value does not change `publishing.ingressName`: the platform services listed in `publishing.exposedServices` keep publishing through the ingress class (or, with `gateway.enabled`, the Gateway namespace) that it names, `tenant-root` by default, so when the root tenant has ingress disabled, set `publishing.ingressName` to the tenant whose ingress publishes them. The default `true` keeps the earlier behaviour. |

#### Monitoring

| Value | Default | Description |
| --- | --- | --- |
| `monitoring.rootEnabled` | `true` | Whether the root tenant hosts the platform metrics and logs stack, that is, whether `Tenant/root` has `spec.monitoring: true`. When `true`, the platform creates the `ExternalName` Services in `cozy-monitoring` that redirect metrics and logs into `tenant-root`. It also picks the store that some platform features read. When `true`, SeaweedFS bucket sizes and, by default, Postgres autoscaling metrics are read from the root tenant's store. When `false`, bucket sizes are read from the store that the namespace's monitoring label names, and turning on Postgres autoscaling needs an explicit `autoscaling.serverAddress`. Nothing sets `spec.monitoring` on the root Tenant from this value: set it to match the root Tenant. With `true` while the root tenant has monitoring disabled, the redirects lead nowhere, fluent-bit silently drops logs, and bucket sizes and Postgres autoscaling have no metrics to read. The default `true` keeps the earlier behaviour of always creating them; the slim variants (`isp-slim`, `isp-slim-generic`, `isp-hosted-slim`) default to `false`. |
| `monitoring.tracingCentralTenantBytesPerSecond` | `0` | The rate, in bytes per second counted uncompressed and before sampling, at which each tenant using shared-central tracing may write into the traces store that `tenant-root` hosts. Each tenant's collector refuses data above it: an OTLP/HTTP sender gets a `429` and retries, while an OTLP/gRPC sender gets `RESOURCE_EXHAUSTED` and drops the spans, so central tenants should export over HTTP. An OTLP/HTTP request larger than 3 MiB gets a `400` and is not retried. `0` keeps the default of about 97 KiB/s, at which one tenant alone cannot fill the disk cap of a default 10Gi store within the two days VictoriaTraces always keeps, so a larger store needs the rate raised with it. The value must be a whole number of bytes per second, or a string of plain decimal digits, up to `1099511627776` (1 TiB/s); anything else, such as `"1Mi"` or `1.5`, fails the platform render. Each collector pod starts with a full bucket, so a pod start lets through up to 5 MiB above the rate, or one second of the pod's share of the rate when that is larger. The rate bounds each tenant, not the sum of all tenants. A change upgrades every release in every tenant once, since it travels in the `cozystack-values` Secret they all read. |

#### Backup storage

| Value | Default | Description |
| --- | --- | --- |
| `backupStorage` | `{}` | S3 coordinates for the platform-managed `cozy-default` BackupClass. The whole block is forwarded into the `backupstrategy-controller` component and deep-merged over its chart defaults; keys include `provisionBucket`, `bucketName`, `endpoint`, `region`, `forcePathStyle`, `systemSecretName`, and `systemNamespaces`. See [Backup Classes]({{% ref "/docs/next/operations/services/backup-classes" %}}) for the knob-by-knob reference. |
| `backupStrategyController` | `{}` | Overrides for the backup strategy objects the platform ships, forwarded as is into the `backupstrategy-controller` component as its `backupStrategyController` values. The knob that needs it is `redisBackupResources`, the requests and limits of the Pod the Redis strategy runs. The restore side holds the whole dataset in memory and writes it to ephemeral storage, so a large Redis needs more memory and `ephemeral-storage` than the defaults, which suit small and medium instances. The `cozy-default-redis` strategy is managed by Helm and a direct edit is reverted on upgrade, so raise the values here. Empty forwards nothing. |

Example under `spec.components.platform.values`:

```yaml
backupStrategyController:
  redisBackupResources:
    requests:
      memory: 2Gi
      ephemeral-storage: 8Gi
    limits:
      memory: 4Gi
      ephemeral-storage: 16Gi
```

#### Branding

| Value | Default | Description |
| --- | --- | --- |
| `branding` | `{}` | UI branding configuration object. See the [White Labeling]({{% ref "/docs/next/operations/configuration/white-labeling" %}}) guide for available fields and usage. Individual fields (e.g., `titleText`, `logoSvg`) have their own defaults when not specified. |

#### Resources

| Value | Default | Description |
| --- | --- | --- |
| `resources.cpuAllocationRatio` | `10` | CPU allocation ratio: `1/cpuAllocationRatio` CPU requested per 1 vCPU. See [Resource Management] for detailed explanation and examples. |
| `resources.memoryAllocationRatio` | `1` | Memory allocation ratio: `1/memoryAllocationRatio` memory requested per unit of configured memory. |
| `resources.ephemeralStorageAllocationRatio` | `40` | Ephemeral storage allocation ratio: `1/ephemeralStorageAllocationRatio` ephemeral storage requested per unit of configured storage. |

#### GPU

| Value | Default | Description |
| --- | --- | --- |
| `gpu.vgpu` | `false` | Grants the root tenant vGPU entitlement. Child tenants also need their own Tenant `gpu.vgpu` and an entitled parent at every level. This is separate from GPU quota. |

This key belongs to the unreleased GPU class configuration. For licensed classes and guest image preparation, see [vGPU guest licensing]({{% ref "/docs/next/virtualization/vgpu-licensing" %}}).

#### KubeVirt

| Value | Default | Description |
| --- | --- | --- |
| `kubevirt.disabledFeatureGates` | `[]` | KubeVirt feature gates to switch off, on top of the ones the platform disables itself (`Template`, `ExternalNetResourceInjection`, and `ImageVolume` on Kubernetes older than 1.35). KubeVirt enables every Beta gate by default; list a gate here when the cluster cannot carry it, for example `ImageVolume` on a container runtime without image volume support. A gate the platform enables cannot be switched off here: the render stops and names the gate. |
| `kubevirt.migrations` | `{}` | Cluster-wide settings forwarded to `spec.configuration.migrations` on the KubeVirt CR. Set them through the platform Package so they are part of the rendered configuration. An empty or null map leaves KubeVirt's defaults unchanged. |

Example under `spec.components.platform.values`:

```yaml
kubevirt:
  migrations:
    bandwidthPerMigration: 625M
    parallelMigrationsPerCluster: 2
    parallelOutboundMigrationsPerNode: 1
```

`bandwidthPerMigration` is a quantity in bytes per second: `625M` is 625,000,000 bytes/s (5 Gbit/s) per migration. This example allows up to two migrations across the cluster and one outbound migration per node.

#### Kubernetes worker images

| Value | Default | Description |
| --- | --- | --- |
| `kubernetesWorkerImage` | `{}` | Values for the optional `cozystack.kubernetes-worker-image` package, forwarded as is into that component. The package keeps a catalog of golden Talos worker OS images as DataVolumes in the `cozy-public` namespace, and a [WorkerClass]({{% ref "/docs/next/kubernetes/worker-classes" %}}) that sets `osImage.builtin` boots the workers of its pools from a storage-level clone of one instead of each worker importing the image from the Talos Image Factory. The package is opt-in: add `cozystack.kubernetes-worker-image` to `bundles.enabledPackages`, since this key alone does not enable it. Empty forwards nothing and keeps the chart defaults. |

The keys the package accepts:

| Key | Default | Description |
| --- | --- | --- |
| `imageFactoryURL` | `"https://factory.talos.dev"` | Base URL of the Talos Image Factory the golden images are imported from, without a trailing slash. Repoint it on an air-gapped or rate-limited cluster. |
| `storageClass` | `"replicated"` | StorageClass of the golden images. It must match the StorageClass of the worker disks that clone them, because CDI cannot clone across StorageClasses; a pool whose StorageClass differs fails its render when it gets new machine templates. Use a class whose volumes are reachable from any node, in practice a replicated DRBD class: cloning on a node-pinned class is unsupported. |
| `storage` | `"6Gi"` | Size of each golden image. It must be at least the imported image size and at most the smallest worker disk that clones it. |
| `images` | one entry | The catalog, a list of entries with `schematicID` and `version` and optionally their own `imageFactoryURL`, `storage` and `storageClass`. Each entry becomes a golden named `talos-worker-<schematicID>-<version>`. |

A list set here replaces the shipped `images` list rather than extending it. A pool whose class names a `(schematicID, version)` pair missing from `images`, or one whose golden failed to import, fails its render when it gets new machine templates, rather than falling back to the HTTP import, so add an entry before any class points at it. An entry is effectively immutable once its golden exists: its size, StorageClass and source URL cannot be patched in place, so treat a change to any of them as a new entry and point the WorkerClass at it. Removing an entry stops managing its golden but does not delete it.

Example under `spec.components.platform.values`:

```yaml
bundles:
  enabledPackages:
    - cozystack.kubernetes-worker-image
kubernetesWorkerImage:
  imageFactoryURL: "https://factory.internal.example.org"
  images:
    - schematicID: "<schematicID>"
      version: "<talos version>"
```

#### Kubernetes etcd

Each tenant Kubernetes cluster runs its own etcd for its control plane, with three members or one. These values choose the StorageClass of its volumes. See [etcd of a tenant Kubernetes cluster][kubernetes-etcd].

| Value | Default | Description |
| --- | --- | --- |
| `kubernetesEtcd.storageClassLocal` | `""` | StorageClass for an etcd with three members. The members replicate the data between themselves, so a node-local class avoids replicating it a second time. Empty uses the default StorageClass of the tenant namespace. |
| `kubernetesEtcd.storageClassReplicated` | `""` | StorageClass for an etcd with one member. A single member has only its volume, so a replicated class lets the data outlive its node. Empty uses the default StorageClass of the tenant namespace. |

An etcd reads these values once, when it is created: changing them affects only etcds created afterwards. They also decide whether a cluster may go from three members to one. That change is refused when the etcd is on the `storageClassLocal` class, or when `storageClassReplicated` is set and the etcd is on another class.

Example under `spec.components.platform.values`, for the `local` and `replicated` StorageClasses that the [installation tutorial][tutorial-storage] creates:

```yaml
kubernetesEtcd:
  storageClassLocal: local
  storageClassReplicated: replicated
```

#### Application defaults

| Value | Default | Description |
| --- | --- | --- |
| `applicationDefaults` | `{}` | Values every new application of a kind starts from, keyed by the plural of its ApplicationDefinition, for example `postgreses` or `kubernetesnodeses`. The API merges an entry into the spec of an application when it is created, under the values the user submitted, and saves the result with the application. Applications that already exist are not changed. See [Application defaults][application-defaults] for the merge rules and how to check an entry. |

#### Internal fields

These fields are managed automatically by the Cozystack operator and should not be modified manually.

| Value | Default | Description |
| --- | --- | --- |
| `sourceRef.kind` | `"OCIRepository"` | Source reference kind for the platform package. |
| `sourceRef.name` | `"cozystack-platform"` | Source reference name. |
| `sourceRef.namespace` | `"cozy-system"` | Source reference namespace. |
| `sourceRef.path` | `"/"` | Source reference path. |
| `migrations.enabled` | `false` | Whether platform migrations are enabled. |
| `migrations.image` | — | Container image used for running platform migrations. |
| `migrations.targetVersion` | — | Target migration version number. |

[application-defaults]: {{% ref "/docs/next/operations/configuration/application-defaults" %}}
[kubernetes-etcd]: {{% ref "/docs/next/kubernetes/etcd" %}}
[tutorial-storage]: {{% ref "/docs/next/getting-started/install-cozystack#3-configure-storage" %}}
[enable-disable]: {{% ref "/docs/next/operations/configuration/components#enabling-and-disabling-components" %}}
[overwrite-parameters]: {{% ref "/docs/next/operations/configuration/components#overwriting-component-parameters" %}}
[Resource Management]: {{% ref "/docs/next/guides/resource-management#cpu-allocation-ratio" %}}
[oidc]: {{% ref "/docs/next/operations/oidc" %}}
[telemetry]: {{% ref "/docs/next/operations/configuration/telemetry" %}}
[kube-ovn]: https://kubeovn.github.io/docs/en/guide/subnet/#join-subnet
