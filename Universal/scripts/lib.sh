#!/usr/bin/env bash
set -Eeuo pipefail

say() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || die "Не найдена команда: $1"; }
is_root() { [ "${EUID:-$(id -u)}" -eq 0 ]; }

valid_domain() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]
}

valid_users() { [[ "$1" =~ ^[1-9][0-9]*$ ]] && [ "$1" -le 100 ]; }

valid_port() { [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }

valid_ipv4() {
  local octet
  IFS=. read -r -a octets <<< "$1"
  [ "${#octets[@]}" -eq 4 ] || return 1
  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] || return 1
    [ "$octet" -le 255 ] || return 1
  done
}

escape_toml() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//$'\n'/}
  value=${value//$'\r'/}
  printf '%s' "$value"
}

atomic_install() {
  local source=$1 target=$2 mode=$3
  local temp="${target}.new.$$"
  install -m "$mode" "$source" "$temp"
  if [ -e "$target" ]; then
    die "Целевой файл уже существует, автоматическая перезапись запрещена: $target"
  fi
  mv -- "$temp" "$target"
}
