# Nix Kubernetes workspace template

Provisions a Coder workspace as a Kubernetes Deployment, based on
[`coder/registry`'s kubernetes example](https://github.com/coder/registry/tree/main/registry/coder/templates/kubernetes),
with a persistent, per-workspace Nix store instead of a stock devcontainer
image.

## Architecture

- **No code-server / browser IDE.** Access is via `coder ssh` or an editor's
  Remote-SSH integration.
- **Single-user, no-daemon Nix**, running as a non-root uid 1000, matching a
  non-privileged pod `security_context`. The workspace image
  (`image/Dockerfile`) installs Nix via the traditional `nixos.org/nix/install`
  script with `--no-daemon` — the Determinate Systems installer has no
  equivalent single-user mode, so it isn't used here.
- **`/nix` is persisted** on the same PVC as `/home/coder`, mounted a second
  time at `/nix` via `sub_path = "_nix"` — i.e. `/home/coder/_nix` on disk is
  bind-mounted to `/nix` in the container. This means Nix packages, flakes,
  and profiles survive a workspace stop/start the same way the home
  directory does.
- Both mounts are empty the first time a workspace's PVC is created, so an
  **initContainer** (`seed-nix`, same image) copies the image's own
  pre-installed `/nix` into the persisted volume on first boot only, gated on
  a `.seed-complete` marker file (not "is the directory empty", which would
  permanently skip re-seeding after a crash mid-copy).
- Nix's default build sandbox needs unprivileged user namespaces, which Talos
  blocks cluster-wide at the kernel level (`user.max_user_namespaces = 0`).
  Rather than requesting a cluster-wide sysctl change for this template, the
  image ships `sandbox = false` in `/etc/nix/nix.conf`.
- Because `/home/coder` is also an empty persisted volume at runtime, the
  `~/.nix-profile` shell integration the installer wrote at image-build time
  doesn't survive a real boot. The image instead bakes a system-wide
  `/etc/profile.d/nix.sh` that sources Nix from a fixed path under `/nix`
  (`/nix/var/nix/profiles/per-user/coder/profile/...`), so every shell
  (agent startup script, `coder ssh`, interactive login) picks it up
  automatically.
- **Each workspace is a Kata microVM** (`runtime_class_name = "kata"`, Cloud
  Hypervisor). The VM is sized from the container's limits, which is why the
  template sets a `cpu` limit: without one the guest gets a single vCPU. The
  home PVC (and `/nix` on it) is shared into the guest over virtio-fs, so
  metadata-heavy work (`nix build`, large `git` checkouts) is slower than on
  runc. Workspaces only schedule on nodes labelled
  `generalprogramming.org/kata=true` and stay Pending if none are.
- Optional one-time dotfiles bootstrap via the `dotfiles_uri` parameter
  (`coder dotfiles`), gated on a marker file in `$HOME`. Nothing personal is
  baked into the image itself.

## Personalization parameters

Workspaces can bootstrap themselves from a Nix flake with Home Manager:

| Parameter | Example | What it does |
|---|---|---|
| `repo_url` | `https://github.com/nepeat/nepeat` | Cloned to `$HOME/.home_repo`, force-synced to the remote every boot |
| `flake_dir` | `nix` | Repo-relative dir containing `flake.nix` (blank = repo root) |
| `hm_config` | `coder` | `homeConfigurations.<name>` activated on first boot |

How it hangs together:

- Workspaces always run as the image's `coder` user (uid 1000) in
  `/home/coder`. Home Manager activation asserts `home.username == $USER`
  and `home.homeDirectory == $HOME`, so the flake output named by
  `hm_config` must declare `home.username = "coder"` and
  `home.homeDirectory = "/home/coder"`. (A previous iteration renamed uid
  1000 at boot to a user-chosen name; it required rewriting
  passwd/group/shadow on every boot and was abandoned as too fragile.)
- **`repo_url` + `flake_dir` + `hm_config`**: the repo is cloned to
  `$HOME/.home_repo`, a checkout *owned by the startup script* — it is
  force-reset (`fetch` + `reset --hard @{upstream}`) to the remote on every
  boot, so git is the source of truth and local edits there don't survive.
  First boot then runs
  `nix run home-manager -- switch -b hm-bak --flake $HOME/.home_repo/<flake_dir>#<hm_config>`
  (gated on a `~/.hm-activated` marker; `-b hm-bak` backs up conflicting
  dotfiles instead of aborting). The flake ref is the *directory*
  containing `flake.nix`, which is why `flake_dir` is a repo-relative path
  rather than a URL to the file.

## Prerequisites

- **Cluster**: an existing Kubernetes cluster. Provisions into the
  `coder-workspaces` namespace by default (see
  `argocd/apps/infra/namespace/base/coder-workspaces.yaml`) — must exist
  before workspaces are created.
- **Image**: `image/Dockerfile` is built and pushed to
  `ghcr.io/general-programming/megarepo/coder-nix-workspace` weekly by
  `.github/workflows/coder-nix-workspace-docker.yaml`. Trigger it manually
  (`workflow_dispatch`) if you need it built sooner than the next scheduled
  run.
- **Authentication**: uses in-cluster auth by default (`use_kubeconfig =
  false`), matching the Coder control plane already running as a pod on the
  same cluster (`argocd/apps/core-services/coder`).

## Pushing the template

The `coder` CLI is available via this repo's `devenv` shell:

```sh
coder templates push nix -d infrastructure/coder/nix-template
```
