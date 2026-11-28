#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib.sh"

DOMAIN=''
USERS=''
PUBLIC_IP=''
SSH_PORT=''

usage() { printf 'Usage: bash scripts/setup.sh [--domain DOMAIN] [--users COUNT] [--public-ip IPv4] [--ssh-port PORT]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || die '--domain requires value'; DOMAIN=$2; shift 2 ;;
    --users) [ "$#" -ge 2 ] || die '--users requires value'; USERS=$2; shift 2 ;;
    --public-ip) [ "$#" -ge 2 ] || die '--public-ip requires value'; PUBLIC_IP=$2; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || die '--ssh-port requires value'; SSH_PORT=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ -n "$DOMAIN" ] || read -r -p 'Домен: ' DOMAIN
[ -n "$USERS" ] || read -r -p 'Количество пользователей: ' USERS
valid_domain "$DOMAIN" || die 'invalid domain'
valid_users "$USERS" || die 'users must be 1..100'

[ -n "$PUBLIC_IP" ] || PUBLIC_IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i == "src") {print $(i+1); exit}}')
[ -n "$PUBLIC_IP" ] || die 'Не удалось определить IPv4; укажите --public-ip'
valid_ipv4 "$PUBLIC_IP" || die 'invalid public IPv4'
if [ -z "$SSH_PORT" ] && command -v sshd >/dev/null 2>&1; then
  SSH_PORT=$(sshd -T 2>/dev/null | awk '$1 == "port" {print $2; exit}')
fi
SSH_PORT=${SSH_PORT:-22}
valid_port "$SSH_PORT" || die 'invalid SSH port'

printf '\nПроверьте параметры установки:\n  домен: %s\n  пользователи: %s\n  IPv4: %s\n  SSH-порт: %s\n' "$DOMAIN" "$USERS" "$PUBLIC_IP" "$SSH_PORT"
read -r -p 'Для продолжения введите INSTALL: ' confirmation
[ "$confirmation" = INSTALL ] || die 'операция отменена'
read -r -p "Разрешить UFW и сохранить SSH-порт $SSH_PORT? Введите UFW: " firewall_confirmation
[ "$firewall_confirmation" = UFW ] || die 'операция отменена; UFW не подтверждён'

bash "$SCRIPT_DIR/bootstrap.sh" --domain "$DOMAIN" --users "$USERS" --public-ip "$PUBLIC_IP" --ssh-port "$SSH_PORT" --install --yes
bash "$SCRIPT_DIR/install.sh" --domain "$DOMAIN" --users "$USERS" --public-ip "$PUBLIC_IP" --ssh-port "$SSH_PORT" --confirm-ssh-firewall --yes
