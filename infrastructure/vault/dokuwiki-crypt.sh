#!/usr/bin/env bash
set +x
set -euo pipefail

password=$(openssl rand -hex 32 | rclone obscure -)
salt=$(openssl rand -hex 32 | rclone obscure -)
printf '{"RCLONE_CONFIG_ARCHIVE_PASSWORD":"%s","RCLONE_CONFIG_ARCHIVE_PASSWORD2":"%s"}\n' "$password" "$salt" |
    bao kv put -mount=secret -cas=0 app/dokuwiki/crypt -
