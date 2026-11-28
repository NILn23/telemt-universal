#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib.sh"

DOMAIN=''
USERS=''
PUBLIC_IP=''
SSH_PORT=22
INSTALL=0
YES=0

usage() {
  cat <<'EOF'
Usage: bash scripts/bootstrap.sh --domain DOMAIN --users COUNT [--public-ip IPv4] [--ssh-port PORT] [--install] [--yes]

Проверяет минимальный Ubuntu 24.04 x86-64 и при явных --install --yes устанавливает
только curl и ca-certificates. Полная установка выполняется отдельной командой install.sh.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || die '--domain requires value'; DOMAIN=$2; shift 2 ;;
    --users) [ "$#" -ge 2 ] || die '--users requires value'; USERS=$2; shift 2 ;;
    --public-ip) [ "$#" -ge 2 ] || die '--public-ip requires value'; PUBLIC_IP=$2; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || die '--ssh-port requires value'; SSH_PORT=$2; shift 2 ;;
    --install) INSTALL=1; shift ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

valid_domain "$DOMAIN" || die 'invalid domain'
valid_users "$USERS" || die 'users must be 1..100'
valid_port "$SSH_PORT" || die 'invalid SSH port'
[ -r /etc/os-release ] || die 'missing /etc/os-release'
. /etc/os-release
[ "$ID" = ubuntu ] && [ "$VERSION_ID" = 24.04 ] || die "Ubuntu 24.04 required: $PRETTY_NAME"
[ "$(uname -m)" = x86_64 ] || die 'x86-64 required'
is_root || die 'run as root'
for command_name in apt-get getent ip ss sort awk grep; do need_cmd "$command_name"; done
if ! command -v dig >/dev/null 2>&1; then
  [ "$INSTALL" -eq 1 ] && [ "$YES" -eq 1 ] || die 'dig отсутствует; для bootstrap укажите --install --yes'
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y dnsutils
fi
need_cmd dig

if command -v curl >/dev/null 2>&1 && dpkg-query -W -f='${Status}' ca-certificates 2>/dev/null | grep -Fqx 'install ok installed' && command -v dig >/dev/null 2>&1; then
  say 'Bootstrap зависимости уже доступны'
  exit 0
fi

[ -n "$PUBLIC_IP" ] || PUBLIC_IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i == "src") {print $(i+1); exit}}')
[ -n "$PUBLIC_IP" ] || die 'Не удалось безопасно определить исходный IPv4; укажите --public-ip'
valid_ipv4 "$PUBLIC_IP" || die 'invalid public IPv4'
if command -v sshd >/dev/null 2>&1; then
  detected_ssh_port=$(sshd -T 2>/dev/null | awk '$1 == "port" {print $2; exit}')
  [ -n "$detected_ssh_port" ] && SSH_PORT=$detected_ssh_port
fi
valid_port "$SSH_PORT" || die 'invalid SSH port'
if ! dns_a_response=$(dig +time=5 +tries=1 +noall +comments +answer A "$DOMAIN" 2>/dev/null); then
  die 'DNS A query execution failed'
fi
dns_a_status=$(printf '%s\n' "$dns_a_response" | awk '/status:/{gsub(/,/, "", $6); print $6; exit}')
[ "$dns_a_status" = NOERROR ] || die "DNS A query failed: ${dns_a_status:-no response}"
mapfile -t dns_a < <(printf '%s\n' "$dns_a_response" | awk '$4 == "A" {print $5}')
[ "${#dns_a[@]}" -eq 1 ] || die "DNS must contain exactly one A record; found ${#dns_a[@]}"
printf '%s\n' "${dns_a[@]}" | grep -Fxq "$PUBLIC_IP" || die "DNS does not contain detected public IPv4 $PUBLIC_IP"
if ! dns_aaaa_response=$(dig +time=5 +tries=1 +noall +comments +answer AAAA "$DOMAIN" 2>/dev/null); then
  die 'DNS AAAA query execution failed'
fi
dns_aaaa_status=$(printf '%s\n' "$dns_aaaa_response" | awk '/status:/{gsub(/,/, "", $6); print $6; exit}')
[ "$dns_aaaa_status" = NOERROR ] || die "DNS AAAA query failed: ${dns_aaaa_status:-no response}"
mapfile -t dns_aaaa < <(printf '%s\n' "$dns_aaaa_response" | awk '$4 == "AAAA" {print $5}')
[ "${#dns_aaaa[@]}" -eq 0 ] || die 'DNS contains AAAA records; IPv4-only deployment requires explicit resolution first'
mapfile -t ssh_listeners < <(ss -H -ltn "sport = :$SSH_PORT")
[ "${#ssh_listeners[@]}" -gt 0 ] || die "SSH listener not found on TCP $SSH_PORT"
say "Проверено: домен=$DOMAIN, пользователей=$USERS, IPv4=$PUBLIC_IP, SSH=$SSH_PORT"
[ "$YES" -eq 1 ] || { read -r -p 'Установить только bootstrap-зависимости? Введите BOOTSTRAP: ' answer; [ "$answer" = BOOTSTRAP ] || die 'операция отменена'; }

[ "$INSTALL" -eq 1 ] && [ "$YES" -eq 1 ] || die 'Для установки bootstrap-зависимостей явно укажите --install --yes'
need_cmd apt-get
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y curl ca-certificates
command -v curl >/dev/null 2>&1 || die 'curl не установлен'
dpkg-query -W -f='${Status}' ca-certificates 2>/dev/null | grep -Fqx 'install ok installed' || die 'ca-certificates не установлен как пакет'
say 'Bootstrap-зависимости установлены; запуск основной установки выполняется отдельно'
