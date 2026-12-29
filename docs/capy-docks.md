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
- **Image:** our own, `ghcr.io/general-programming/megarepo/capy-dock`. It is
  Capy's image plus PostgreSQL 18, a C compiler, `pkg-config`, `binutils`,
  `ripgrep`, `jq` and the libraries that Playwright's WebKit needs, from
  `infrastructure/capy-dock/Dockerfile`. It is public, so put no secret in it.

```sh
kubectl -n capy-docks logs deploy/capy-dock-connector
kubectl -n capy-docks get pod,pvc -l app.kubernetes.io/part-of=capy-dock
```

No controller owns the sandbox pods, so `kubectl drain` refuses a node that runs
one unless you add `--force`. That stops the work in the sandbox. Its files stay,
and the next message starts it on another node.

## Update the connector and the sandbox image

Each CLI version starts sandboxes from an image of the same version, so change
them in one commit. The connector does not update itself. If Capy refuses its
version, the pod restarts in a loop and its log says so.

Renovate opens that change as the `capy dock` pull request, with the CLI version,
its checksum and our image. `.github/workflows/capy-dock-release.yaml` looks for a
new stable release every 6 hours, builds and tests our image for it, and only
then lists the release in
[capy-dock-release](https://github.com/general-programming/megarepo/releases/tag/capy-dock-release),
where Renovate finds it. So there is no pull request as long as the image is
missing. Start the workflow by hand to skip the wait.

The same workflow checks each pull request that touches the dock: version,
checksum and image have to belong together, and the image has to be built from the
Dockerfile in that pull request. GitHub does not enforce the check, so merge only
when it is green. If Renovate changes the checksum or digest of an unchanged
version, Capy replaced a published file: find out why before you merge it.

Before you merge:

1. Compare `dispatch.sh` with the script in Capy's guide, and keep the lines
   marked `sea1:`. Renovate does not look at it.
2. Running sandboxes continue. The connector finishes a start or wake before it
   stops; one older than 0.14.1 cuts it off, so then merge while no thread is
   starting or waking.

After you merge, the connector's log names the image it uses. It must be the one
in `prepull.yaml`.

Existing sandboxes keep their old image. After an update, a wake can take a
minute longer while a node downloads that image again. Do not delete old versions
of our image on GitHub while a sandbox may still need them.

`kubectl` in `base/connector.yaml` should match the cluster's version.

### Change what is in the image

Change the Dockerfile in a pull request. The check builds the image, fails, and
names the line that `base/prepull.yaml` needs. Put it in the same pull request.

### Go back to Capy's image

If our image is broken, name Capy's in `base/prepull.yaml`. The connector takes it
from there, and the check accepts it:

```sh
v=0.14.1 # CAPY_CLI_VERSION in base/kustomization.yaml
# An empty config, because a stored ghcr.io login can be refused.
digest=$(DOCKER_CONFIG=$(mktemp -d) docker buildx imagetools inspect \
  "ghcr.io/scrapybara/capy-dock:$v" --format '{{json .Manifest.Digest}}' | tr -d '"')
sed -i "s|image: .*|image: ghcr.io/scrapybara/capy-dock:$v@$digest|" \
  argocd/apps/infra/capy-docks/base/prepull.yaml
```

If our image cannot be built for a new release, the workflow fails and Renovate
offers nothing; the dock continues with the old version. To update anyway, also
change the version and checksum in `base/kustomization.yaml`:

```sh
curl -fsS "https://downloads.capy.ai/stable/dock/$v/SHA256SUMS" | grep linux-x64
```

New sandboxes then lack the programs that we add. Renovate does not follow Capy's
image, so put ours back when it builds again.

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
