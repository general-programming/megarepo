#!/usr/bin/env bash
# dispatch.sh (Kubernetes)
# From https://docs.capy.ai/docks/kubernetes. Changes for sea1 are marked "sea1:".
set -euo pipefail

NS="${CAPY_K8S_NAMESPACE:-capy-docks}"
STORAGE_SIZE="${CAPY_K8S_STORAGE_SIZE:-40Gi}"
op="$CAPY_DOCK_OPERATION"
dock_id="${CAPY_DOCK_ID:?CAPY_DOCK_ID is required}"
id="${CAPY_SANDBOX_ID:-}"

# Derive a DNS-1123 name (lowercase alphanumeric and hyphens) so verification IDs like dockv_* are valid.
k8s_name=""
if [ -n "$id" ]; then
  if command -v sha256sum >/dev/null 2>&1; then
    digest=$(printf '%s:%s' "$dock_id" "$id" | sha256sum | cut -c1-16)
  else
    digest=$(printf '%s:%s' "$dock_id" "$id" | shasum -a 256 | cut -c1-16)
  fi
  k8s_name="capy-dock-${digest}"
fi

# A pod that is still Pending after 5 minutes failed to start, so it doesn't count as running.
active='def active: .status.phase == "Running" or (.status.phase == "Pending" and (.metadata.creationTimestamp | fromdate) > now - 300);'

# Folders that sandbox users can write to: work, home, and where nvm, npm, corepack and cargo install tools.
kept_dirs="/workspace /home/user /usr/local/share/nvm /usr/local/share/corepack /usr/local/cargo /usr/local/rustup"

case "$op" in
  spawn)
    created=false
    cpus="$CAPY_DOCK_CPUS"
    memory="$CAPY_DOCK_MEMORY_MB"
    image="$CAPY_DOCK_IMAGE"
    kept="$kept_dirs"
    pvc=$(kubectl -n "$NS" get pvc "$k8s_name" --ignore-not-found -o json)
    if [ -n "$pvc" ]; then
      # Capy sends the thread's machine size only when it creates a sandbox, so a wake reads it from the PVC.
      # It also keeps the image, because the tools copied to the volume belong to that image.
      cpus=$(jq -r --arg default "$cpus" '.metadata.annotations["capy.ai/cpus"] // $default' <<<"$pvc")
      memory=$(jq -r --arg default "$memory" '.metadata.annotations["capy.ai/memory-mb"] // $default' <<<"$pvc")
      image=$(jq -r --arg default "$image" '.metadata.annotations["capy.ai/image"] // $default' <<<"$pvc")
      # Earlier versions of this script kept only /workspace, at the root of the volume.
      kept=$(jq -r '.metadata.annotations["capy.ai/kept-dirs"] // empty' <<<"$pvc")
    else
      created=true
      kubectl -n "$NS" apply -f - <<EOF >/dev/null
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: ${k8s_name}
  labels:
    app.kubernetes.io/part-of: capy-dock
    capy.dock.id: "${dock_id}"
  annotations:
    capy.ai/sandbox-id: "${id}"
    capy.ai/cpus: "${cpus}"
    capy.ai/memory-mb: "${memory}"
    capy.ai/image: "${image}"
    capy.ai/kept-dirs: "${kept}"
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: ${STORAGE_SIZE}
EOF
    fi

    cleanup_secret() {
      kubectl -n "$NS" delete secret "${k8s_name}-env" --ignore-not-found >/dev/null 2>&1 || true
    }
    trap cleanup_secret ERR
    jq -n --arg name "${k8s_name}-env" --arg ns "$NS" --arg dock "$dock_id" '{
      apiVersion: "v1",
      kind: "Secret",
      metadata: { name: $name, namespace: $ns, labels: { "app.kubernetes.io/part-of": "capy-dock", "capy.dock.id": $dock } },
      type: "Opaque",
      stringData: (
        {
          CAPY_GATEWAY: env.CAPY_GATEWAY,
          CAPY_SANDBOX_TOKEN: env.CAPY_SANDBOX_TOKEN,
          CAPY_DOCK_AUTHORITY_KEY: env.CAPY_DOCK_AUTHORITY_KEY,
          CAPY_DOCK_DESKTOP: (env.CAPY_DOCK_DESKTOP // "1")
        }
        + (if (env.CAPY_GIT_PROXY_HOST // "") != "" then { CAPY_GIT_PROXY_HOST: env.CAPY_GIT_PROXY_HOST } else {} end)
      )
    }' | kubectl -n "$NS" apply -f - >/dev/null

    # sea1: reserve half the CPU limit, so that more sandboxes fit. Memory stays reserved in full.
    resources="{requests: {cpu: \"$((cpus * 500))m\", memory: \"${memory}Mi\"}, limits: {cpu: \"${cpus}\", memory: \"${memory}Mi\"}}"
    init='[]'
    mounts='[{name: workspace, mountPath: /workspace}]'
    if [ -n "$kept" ]; then
      # On the first start, copy the image's own files to the volume.
      init="[{name: copy, image: \"${image}\", command: [sh, -c, 'set -e; [ ! -e /disk/ready ] || exit 0; for dir in ${kept}; do [ ! -d \$dir ] || cp -a --parents \$dir /disk; done; touch /disk/ready'], resources: ${resources}, volumeMounts: [{name: workspace, mountPath: /disk}]}]"
      mounts=$(jq -nc --arg kept "$kept" '$kept | split(" ") | map({name: "workspace", mountPath: ., subPath: .[1:]})')
    fi

    kubectl -n "$NS" delete pod "$k8s_name" --ignore-not-found --wait=true >/dev/null
    kubectl -n "$NS" apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata:
  name: ${k8s_name}
  labels:
    app.kubernetes.io/part-of: capy-dock
    capy.dock.id: "${dock_id}"
  annotations:
    capy.ai/sandbox-id: "${id}"
spec:
  # sea1: every node is a control plane node and agents run arbitrary code here, so each sandbox is a microVM.
  runtimeClassName: kata
  automountServiceAccountToken: false
  restartPolicy: Never
  terminationGracePeriodSeconds: 5
  initContainers: ${init}
  containers:
    - name: sandbox
      image: ${image}
      command: ["sh", "-c", "(su -s /bin/sh user -c 'test -w /workspace' || chown user:user /workspace) && rm -f /etc/capy-dock/sandbox-token && exec /usr/local/bin/node /opt/capy/capy-dock-agent.mjs"]
      securityContext: {capabilities: {drop: [MKNOD, NET_RAW, SETFCAP]}}
      envFrom:
        - secretRef:
            name: ${k8s_name}-env
      resources: ${resources}
      volumeMounts: ${mounts}
  volumes:
    - name: workspace
      persistentVolumeClaim:
        claimName: ${k8s_name}
EOF
    trap - ERR
    printf '{"exists":true,"running":true,"created":%s,"isolated":true}\n' "$created"
    ;;
  pause)
    rc=0
    kubectl -n "$NS" delete secret "${k8s_name}-env" --ignore-not-found >/dev/null || rc=$?
    kubectl -n "$NS" delete pod "$k8s_name" --ignore-not-found >/dev/null || rc=$?
    exit "$rc"
    ;;
  delete)
    rc=0
    kubectl -n "$NS" delete secret "${k8s_name}-env" --ignore-not-found >/dev/null || rc=$?
    kubectl -n "$NS" delete pod "$k8s_name" --ignore-not-found >/dev/null || rc=$?
    kubectl -n "$NS" delete pvc "$k8s_name" --ignore-not-found >/dev/null || rc=$?
    exit "$rc"
    ;;
  status)
    pvc=$(kubectl -n "$NS" get pvc "$k8s_name" --ignore-not-found -o name)
    pod=$(kubectl -n "$NS" get pod "$k8s_name" --ignore-not-found -o json)
    if [ -z "$pvc" ] && [ -z "$pod" ]; then
      printf '{"exists":false,"running":false}\n'
      exit 2
    fi
    jq -cn --argjson pod "${pod:-null}" "$active"'
      if ($pod | active) then { exists: true, running: true, isolated: true }
      else {
        exists: true,
        running: false,
        isolated: true,
        finishedAt: ($pod.status.containerStatuses[0]?.state.terminated.finishedAt // (now | todate))
      } end
    '
    ;;
  list)
    kubectl -n "$NS" get pvc,pod -l "capy.dock.id=${dock_id}" -o json | jq -c "$active"'
      (.items | map(select(.kind == "Pod" and active) | .metadata.annotations["capy.ai/sandbox-id"] // empty)) as $running
      | {
          sandboxes: (
            [.items[].metadata.annotations["capy.ai/sandbox-id"] // empty]
            | unique
            | map({
                sandbox: .,
                exists: true,
                running: (. as $id | ($running | index($id)) != null),
                isolated: true
              })
          )
        }
    '
    ;;
  commit|image_list|image_delete)
    exit 3
    ;;
  *)
    exit 1
    ;;
esac
