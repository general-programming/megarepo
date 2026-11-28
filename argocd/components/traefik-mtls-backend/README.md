# mutual TLS for internal HTTP services

The `internal-issuer` Kustomize component creates a namespace-local signing CA and a cert-manager `Issuer` named `service-mtls`. Each namespace gets an independent key. Git stores the issuer and certificate specifications. cert-manager generates and renews the Secrets.

The `traefik-mtls-backend` component includes that issuer, a client certificate for Traefik, and a TLS sidecar for opted-in Deployments. The sidecar verifies the client chain and the exact DNS SAN `traefik.traefik.svc.cluster.local`. Traefik verifies each backend's service DNS name and presents its client certificate. The application accepts HTTP over pod loopback.

## adopt a backend

1. In the workload kustomization, label the Deployment object `security.generalprogramming.org/traefik-mtls: "true"`. On its pod template, set the annotation `security.generalprogramming.org/local-port` to the application's HTTP port. Add a Secret volume named `mtls-identity` containing its server leaf and chain. Grant the sidecar's nonroot UID read access using the pod's fsGroup. Only the sidecar mounts this volume.
2. Include the workload kustomization as a resource, then include this component in its overlay. The Deployment label must be present when the component's patch runs. Create a server-only Certificate for each backend, signed by `service-mtls`, with its fully qualified Service DNS name. Declare a ServersTransport with this exact `serverName`, client Secret `traefik-backend-client`, and the issuing CA from that Secret. For a non-Traefik client, use the issuer component alone, issue a separate client-only identity and authorize that caller explicitly at the server.
3. Allow Traefik to reach the backend pods on TCP 9443 in both directions' network policies. Roll out certificates and sidecars first. Once all replicas serve TLS, update the Service annotations and `targetPort: backend-mtls` together. Check the rendered Service, its live EndpointSlices and a request through the proxy. Bind the application to loopback, move its probes to local checks and remove the old network allowances.
4. Check the intended client succeeds, a client with no certificate fails, and a certificate signed by an unrelated CA fails. A client from the right CA with the wrong DNS SAN must also fail at the backend. Verify after renewal that new connections serve the replacement leaf.

The [Mastodon overlay](../../apps/erin-apps/mastodon-coolmathgames/sea1) contains two working backends, each with its own server key. The [SEA1 tunnel](../../apps/infra/traefik/sea1) shows the other direction. For the Mastodon hostname, cloudflared forwards to a loopback client proxy, which validates the public origin certificate for `coolmathgam.es` and presents its own client certificate to Traefik. Public browsers and federation peers use ordinary HTTPS to Cloudflare. The TLSOption applies only to this origin hostname.

## trust and renewal

Access to create Certificates or CertificateRequests, read private-key Secrets, or deploy pods that mount those Secrets is privileged within the namespace. Restrict all three. Keep the CA signing Secret out of workload volumes. Traefik's inbound `RequireAndVerifyClientCert` trusts any client-auth leaf signed by the configured CA. Reserve the origin issuer in the Traefik namespace for that authorized client group. Use a separate signing CA for a different trust group.

The leaves last 30 days and renew 10 days before expiry with a new key. Secret volumes must be mounted as directories so Kubernetes can project updates. Ghostunnel rereads its credentials every minute. Traefik watches the Secrets referenced by ServersTransport and TLSOption.

Plan root rollover before the five-year CA expires. Introduce a second issuer and temporarily distribute a public trust bundle containing both roots to each verifier, keeping the old local identity active. Reissue client and server leaves, observe the new issuer on every path, then retire the old trust anchor. Replacing a CA Secret alone does not trigger leaf reissuance. [cert-manager CA issuer guidance](https://cert-manager.io/docs/configuration/ca/)

For a TCP datastore, the [Mastodon client templates](../../apps/erin-apps/mastodon-coolmathgames/sea1/datastore-clients/templates.yaml) show how to give an application a loopback adapter. Kustomize copies each local-only PodTemplate's restartable init container and Secret volume into the roles that use it. The exporter has a separate identity, and streaming only receives the queue identity. The startup probe makes the application wait for its TLS upstream. Kubernetes stops these sidecars when a Job finishes. Where drivers support both peer verification and client credentials, they can use their native TLS connection, as in the [PostgreSQL clients](../../apps/erin-apps/mastodon-coolmathgames/sea1/postgres-mtls/clients).

With Cloudflare Tunnel, recycle the connectors during a change in Traefik's hostname TLS policy. Existing pooled origin connections can receive HTTP 421 until they reconnect under the new policy. Verify both an external request through Cloudflare and a fresh connection through each connector.
