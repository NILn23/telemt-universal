#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"
exec bash "$SCRIPT_DIR/preflight_v2.sh" "$@"

DOMAIN=''
USERS=''
CHECK_ONLY=0

usage() {
  cat <<'EOF'
Использование: preflight.sh --domain DOMAIN --users COUNT [--check-only]
Проверяет Ubuntu 24.04 x86-64, root, команды, DNS, порты и существующие службы.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || die 'Для --domain требуется значение'; DOMAIN=$2; shift 2 ;;
    --users) [ "$#" -ge 2 ] || die 'Для --users требуется значение'; USERS=$2; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Неизвестный аргумент: $1" ;;
  esac
done

[ -n "$DOMAIN" ] && valid_domain "$DOMAIN" || die 'Домен должен быть полным DNS-именем'
[ -n "$USERS" ] && valid_users "$USERS" || die 'Количество пользователей: целое число от 1 до 100'
[ -r /etc/os-release ] || die 'Не найден /etc/os-release'
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = ubuntu ] && [ "${VERSION_ID:-}" = 24.04 ] || die "Требуется Ubuntu 24.04 LTS, обнаружено ${PRETTY_NAME:-неизвестно}"
[ "$(uname -m)" = x86_64 ] || die "Требуется x86-64, обнаружено $(uname -m)"
is_root || die 'Запустите установщик от root'

for command_name in apt-get getent grep install ss systemctl uname; do
  need_cmd "$command_name"
done

if ! getent ahostsv4 "$DOMAIN" >/dev/null 2>&1; then
  die "Для домена не найдена IPv4 DNS-запись: $DOMAIN"
fi

if ss -H -ltn '( sport = :80 or sport = :443 )' 2>/dev/null | grep -q .; then
  die 'Порт 80 или 443 уже занят; действующую конфигурацию не перезаписываем'
fi
for service in telemt nginx; do
  if systemctl is-active --quiet "$service" 2>/dev/null; then
    die "Служба уже активна: $service"
  fi
done

say "Preflight успешно пройден: Ubuntu 24.04 x86-64, домен $DOMAIN, пользователей $USERS"
[ "$CHECK_ONLY" -eq 1 ] || say 'Изменения ещё не выполнялись; используйте install.sh для установки'
