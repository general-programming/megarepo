#!/usr/bin/env bash
# Installs the pinned Capy CLI, writes the dock config and runs the connector.
set -euo pipefail

archive="capy-dock-linux-x64.tar.gz"
mkdir -p "$HOME"
cd "$HOME"
curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "$archive" \
  "https://downloads.capy.ai/stable/dock/${CAPY_CLI_VERSION}/${archive}"
echo "${CAPY_CLI_SHA256}  ${archive}" | sha256sum -c -
tar -xzf "$archive"
rm "$archive"

capy="$HOME/capy-dock/bin/capy"
"$capy" dock verify

# The config holds only the token and these flags, so a new pod gets the same one.
CAPY_DOCK_TOKEN="$(cat /run/capy-dock-token/CAPY_DOCK_TOKEN)" \
  "$capy" dock init --dispatch /opt/capy/dispatch.sh --image "$SANDBOX_IMAGE"
exec "$capy" dock serve
