# Capy dock on sea1

The Capy org dock `sea1-k8s` runs each Capy thread as a pod on sea1. ArgoCD
deploys it from `argocd/apps/infra/capy-docks`; Capy's own guide is
<https://docs.capy.ai/docks/kubernetes>.

- **Connector:** the Deployment `capy-dock-connector` starts, stops and deletes
  sandboxes with `dispatch.sh`. Run only one: a second connector with the same
  token replaces the first.
- **Sandboxes:** one Kata pod and one 40 Gi volume per thread. When a thread is
  idle its pod is deleted and the volume stays, for up to 14 days. The volume
  holds `/workspace`, the home folder and installed tools; nothing else
  survives.
- **Size:** each sandbox reserves half of its CPU limit and all of its memory. A
  default one reserves 2 CPUs and 16 GB, and can use 4 CPUs.
- **Network:** sandboxes reach the internet over IPv4, and nothing in the
  cluster or on our private networks except DNS. Public addresses are open on
  purpose, sea1's included. Their traffic leaves from sea1's public address, so
  do not trust that address anywhere.
- **Root in a sandbox:** agents can use `sudo` without a password, inside the
  microVM. Sandboxes created before CLI 0.14.1 have no `sudo`.
- **Limits in a sandbox:** no Docker and no port previews.

```sh
kubectl -n capy-docks logs deploy/capy-dock-connector
kubectl -n capy-docks get pod,pvc -l app.kubernetes.io/part-of=capy-dock
```

No controller owns the sandbox pods, so `kubectl drain` refuses a node that runs
one unless you add `--force`. That stops the work in the sandbox. Its files stay,
and the next message starts it on another node.

## Update the connector and the sandbox image

Each CLI version starts sandboxes from one exact image, so change them in one
commit. The connector does not update itself. If Capy refuses its version, the
pod restarts in a loop and its log says so.

Renovate opens that change as the `capy dock` pull request. It cannot compute the
checksum itself, so `.github/workflows/capy-dock-release.yaml` publishes the
version, checksum and image digest of the stable release every 6 hours, in the
[capy-dock-release](https://github.com/general-programming/megarepo/releases/tag/capy-dock-release)
release. Start the workflow by hand to skip the wait. A pull request that changes
the checksum or digest of an unchanged version means that Capy replaced a
published file: find out why before you merge it.

Before you merge, do step 2 below. Renovate does not look at `dispatch.sh`.

To make the change by hand:

```sh
v=$(curl -fsS https://downloads.capy.ai/stable/dock/latest)
curl -fsS "https://downloads.capy.ai/stable/dock/$v/SHA256SUMS" | grep linux-x64
# An empty config, because a stored ghcr.io login can be refused.
DOCKER_CONFIG=$(mktemp -d) docker buildx imagetools inspect "ghcr.io/scrapybara/capy-dock:$v" | grep -m1 Digest
```

1. Put the version and checksum in `base/kustomization.yaml`, and the image with
   its digest in `base/prepull.yaml`.
2. Compare `dispatch.sh` with the script in Capy's guide, and keep the lines
   marked `sea1:`.
3. Running sandboxes continue. The connector finishes a start or wake before it
   stops; one older than 0.14.1 cuts it off, so then merge while no thread is
   starting or waking.
4. The connector's log names the image it uses. It must be the one in
   `prepull.yaml`.

Existing sandboxes keep their old image. After an update, a wake can take a
minute longer while a node downloads that image again.

`kubectl` in `base/connector.yaml` should match the cluster's version.

## Rotate the token

This ends every sandbox on the dock, and their threads continue in empty ones.
Have the agents push their work first.

1. In Capy, open Settings → Organization → Docks and choose **Rotate token** in
   the dock's menu.
2. Save the new token in Vault:

   ```sh
   read -rsp 'Dock token: ' t; echo
   printf %s "$t" | bao kv put secret/app/capy-docks CAPY_DOCK_TOKEN=-; unset t
   ```

3. Within about a minute the new token reaches the cluster and Reloader restarts
   the connector.

The old volumes stay until Capy deletes them, 14 days after their last use.

## Remove the dock

1. Have the agents push their work.
2. In the dock's menu, choose **End all sandboxes** while the connector runs.
   Check that `kubectl -n capy-docks get pvc` lists nothing.
3. Choose **Remove dock**.
4. Delete `argocd/apps/infra/capy-docks`,
   `argocd/apps/infra/namespace/sea1/capy-docks.yaml`, this page, and the
   `capy-docks` parts of `infrastructure/vault`. ArgoCD then deletes the
   namespace with everything left in it.
5. Clean up Vault:

   ```sh
   bao delete auth/kubernetes-sea1/role/vso-capy-docks
   bao policy delete vso-sea1-capy-docks
   bao kv metadata delete secret/app/capy-docks
   ```
