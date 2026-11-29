#!/usr/bin/env bash
# Render <cluster>/clusterconfig/<host>.yaml for every nodes.tsv row:
# gen config (contract, secrets) + install image + all/, <role>/, node/<host>/ patches.
#
#   render.sh <cluster-dir>
set -euo pipefail
cd "$1"; source cluster.env; umask 077; mkdir -p clusterconfig; chmod 700 clusterconfig
base=$(mktemp -d); trap 'rm -rf "$base"' EXIT
# Decrypt into a variable, not <(sops ...): a failed process substitution would not stop the script.
secrets=$(sops -d talsecret.sops.yaml)
talosctl gen config "$CLUSTER" "$ENDPOINT" --with-secrets <(printf '%s\n' "$secrets") \
  --talos-version "$CONTRACT" --kubernetes-version "$K8S" --install-disk "$INSTALL_DISK" \
  --with-docs=false --with-examples=false --output-types controlplane,worker -o "$base"
unset secrets
while read -r host _ role schematic installer; do
  [[ -z $host || $host == \#* ]] && continue
  # Assigned first: a failed $(<file) inside printf's arguments would not stop the script.
  id=$(<"schematics/$schematic.id"); [[ -n $id ]]
  printf 'machine:\n  install:\n    image: factory.talos.dev/%s/%s:%s\n' "$installer" "$id" "$TALOS" > "$base/image.yaml"
  args=(-p "@$base/image.yaml")
  # Node patches go here, not to gen config: --config-patch lands before role patches.
  for f in patches/all/*.yaml "patches/$role"/*.yaml "patches/node/$host"/*.yaml; do
    [[ -e $f ]] && args+=(-p "@$f")
  done
  talosctl machineconfig patch "$base/$role.yaml" "${args[@]}" -o "clusterconfig/$host.yaml"
  # gen config accepts invalid legacy patches under a newer contract; only validate rejects them.
  talosctl validate --mode metal -c "clusterconfig/$host.yaml" >/dev/null
done < nodes.tsv
