#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

if [ "${1:-}" = '-h' ] || [ "${1:-}" = '--help' ]; then
  printf 'Usage: bash scripts/install.sh --domain DOMAIN --users COUNT --public-ip IPv4 --ssh-port PORT [--dry-run] [--yes]\n'
  exit 0
fi

# Запуск через bash не зависит от executable bit после распаковки ZIP.
if ! command -v curl >/dev/null 2>&1 || ! command -v dig >/dev/null 2>&1 || ! dpkg-query -W -f='${Status}' ca-certificates 2>/dev/null | grep -Fqx 'install ok installed'; then
  printf '[ERROR] Необходим bootstrap: bash "%s/bootstrap.sh" --domain DOMAIN --users COUNT --install --yes\n' "$SCRIPT_DIR" >&2
  exit 1
fi

exec bash "$SCRIPT_DIR/install_v2.sh" "$@"
