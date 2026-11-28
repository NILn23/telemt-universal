#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd); ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
. "$SCRIPT_DIR/lib.sh"
CONFIG=/etc/telemt/telemt.toml
if [ -t 1 ] && [ -t 2 ]; then C_GREEN=$'\033[32m'; C_RED=$'\033[31m'; C_YELLOW=$'\033[33m'; C_RESET=$'\033[0m'; else C_GREEN= C_RED= C_YELLOW= C_RESET=; fi
ok(){ printf '%s[OK]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }; fail(){ printf '%s[FAIL]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }
root(){ is_root || fail 'требуются права root'; }
py(){ python3 "$SCRIPT_DIR/user_manage.py" "$@"; }
detect_domain(){ python3 - "$CONFIG" <<'PY'
import sys, tomllib
try:
    data=tomllib.load(open(sys.argv[1], 'rb'))
    value=data.get('censorship', {}).get('tls_domain', '')
    if value and isinstance(value, str): print(value)
except Exception: pass
PY
}
detect_ssh_port(){ sshd -T 2>/dev/null | awk '$1 == "port" {print $2; exit}' || true; }
menu_status(){ local domain port version active host; host=$(hostname 2>/dev/null || printf unknown); domain=$(detect_domain || true); port=$(detect_ssh_port || true); version=$(/usr/local/bin/telemt --version 2>/dev/null | awk 'NR==1{print; exit}' || true); active=$(systemctl is-active telemt 2>/dev/null || printf unknown); printf 'Хост: %s | Домен: %s | SSH-порт: %s | Telemt: %s | Служба: %s\n' "$host" "${domain:-не определён}" "${port:-не определён}" "${version:-не определена}" "$active"; }
menu_run(){ if "$@"; then :; else warn 'операция завершилась ошибкой; меню продолжает работу'; fi; }
usage(){ cat <<'EOF'
Usage: bash scripts/manage.sh <command>
  menu | diagnose --domain DOMAIN | users list|show-links|add|remove
  updates ubuntu-check|ubuntu-apply --yes|telemt-check|telemt-apply --yes
  telemt-rollback --version VERSION --yes | ssl-check --domain DOMAIN | restart
EOF
}
apply_user(){ root; local op=$1 name=$2 yes=${3:-0} candidate backup owner mode
  exec 9>"$CONFIG.lock"; flock -n 9 || fail 'конфигурация уже изменяется другим процессом'
  if [ "$op" = remove ] && [ "$yes" -ne 1 ]; then read -r -p "Удалить пользователя $name? Введите DELETE: " answer; [ "$answer" = DELETE ] || fail 'операция отменена'; fi
  candidate=$(py "$op" --config "$CONFIG" --name "$name" | sed -n 's/^TEMP_PATH=//p'); [ -n "$candidate" ] || fail 'кандидат не создан'
  owner=$(stat -c '%u:%g' "$CONFIG"); mode=$(stat -c '%a' "$CONFIG"); backup=$(mktemp /run/telemt-config-backup.XXXXXX); cp -a -- "$CONFIG" "$backup"
  cleanup(){ rm -f -- "$candidate" "$backup"; }; trap cleanup RETURN
  chown "${owner%:*}:${owner#*:}" "$candidate"; chmod "$mode" "$candidate"; mv -f -- "$candidate" "$CONFIG"
  if ! systemctl restart telemt || ! systemctl is-active --quiet telemt; then install -o "${owner%:*}" -g "${owner#*:}" -m "$mode" -- "$backup" "$CONFIG"; systemctl restart telemt || true; fail 'Telemt не принял новую конфигурацию; выполнен откат'; fi
  ok "пользовательская конфигурация применена: $name"
}
ssl_check(){ root; local domain=$1; valid_domain "$domain" || fail 'недопустимый домен'; curl --fail --silent --show-error --max-time 10 --resolve "$domain:8443:127.0.0.1" "https://$domain:8443/" >/dev/null || fail 'локальный HTTPS недоступен'; curl -4 --fail --silent --show-error --max-time 10 "https://$domain/" >/dev/null || fail 'публичный HTTPS недоступен по IPv4'; ok 'HTTPS проверен'; }
# Menu subprocesses are always started explicitly through bash; this remains
# independent of executable bits after ZIP extraction.
menu_run(){ if bash "$SCRIPT_DIR/manage.sh" "${@:2}"; then :; else warn 'operation failed; menu continues'; fi; }
case "${1:-menu}" in
  -h|--help) usage;; menu) root; while :; do printf '\nTelemt Universal\n'; menu_status; printf '1) Диагностика\n2) Пользователи\n3) Показать ссылки\n4) Добавить пользователя\n5) Удалить пользователя\n6) Проверка обновлений\n7) Обновить Ubuntu\n8) Обновить Telemt\n9) Откат Telemt\n10) Проверка SSL\n11) Перезапуск Telemt\n0) Выход\n'; read -r -p 'Выбор: ' choice; case "$choice" in 1) d=$(detect_domain); p=$(detect_ssh_port); [ -n "$d" ] && menu_run "$0" diagnose --domain "$d" --ssh-port "${p:-22}" || warn 'домен не определён';; 2) menu_run "$0" users list;; 3) d=$(detect_domain); [ -n "$d" ] && menu_run "$0" users show-links --domain "$d" || warn 'домен не определён';; 4) read -r -p 'Имя: ' n; menu_run "$0" users add --name "$n";; 5) read -r -p 'Имя: ' n; menu_run "$0" users remove --name "$n";; 6) menu_run "$0" updates ubuntu-check; menu_run "$0" updates telemt-check;; 7) read -r -p 'Подтвердите обновление Ubuntu (UPDATE): ' a; [ "$a" = UPDATE ] && menu_run "$0" updates ubuntu-apply --yes || warn 'операция отменена';; 8) read -r -p 'Подтвердите обновление Telemt (UPDATE): ' a; [ "$a" = UPDATE ] && menu_run "$0" updates telemt-apply --yes || warn 'операция отменена';; 9) read -r -p 'Версия: ' v; read -r -p 'Подтвердите откат (ROLLBACK): ' a; [ "$a" = ROLLBACK ] && menu_run "$0" telemt-rollback --version "$v" --yes || warn 'операция отменена';; 10) d=$(detect_domain); [ -n "$d" ] && menu_run "$0" ssl-check --domain "$d" || warn 'домен не определён';; 11) read -r -p 'Подтвердите перезапуск (RESTART): ' a; [ "$a" = RESTART ] && menu_run "$0" restart || warn 'операция отменена';; 0) exit 0;; *) warn 'неизвестный пункт';; esac; done;;
  diagnose) root; shift; bash "$SCRIPT_DIR/diagnose_v2.sh" "$@";;
  users) root; sub=${2:-list}; case "$sub" in list) py list --config "$CONFIG";; show-links) shift 2; bash "$SCRIPT_DIR/show-links.sh" "$@";; add|remove) [ "$#" -ge 4 ] && [ "$3" = --name ] || fail 'требуется --name NAME'; user_name=$4; confirm=0; [ "${5:-}" = --yes ] && confirm=1; apply_user "$sub" "$user_name" "$confirm";; *) usage; exit 2;; esac;;
  updates) root; case "${2:-}" in ubuntu-check) apt-get -s upgrade | awk '/^Inst /{n++} END{print "UPGRADABLE=" (n+0)}';; ubuntu-apply) [ "${3:-}" = --yes ] || fail 'требуется --yes'; apt-get update && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y; [ ! -e /var/run/reboot-required ] && ok 'перезагрузка не требуется' || printf '[WARN] требуется плановая перезагрузка\n';; telemt-check) python3 "$SCRIPT_DIR/telemt_update.py" check;; telemt-apply) [ "${3:-}" = --yes ] || fail 'требуется --yes'; python3 "$SCRIPT_DIR/telemt_update.py" apply-latest;; *) usage; exit 2;; esac;;
  telemt-rollback) root; [ "${2:-}" = --version ] && [ "${4:-}" = --yes ] || fail 'требуются --version VERSION --yes'; python3 "$SCRIPT_DIR/telemt_update.py" rollback --version "$3";;
  ssl-check) root; [ "${2:-}" = --domain ] || fail 'требуется --domain DOMAIN'; ssl_check "$3";;
  restart) root; systemctl restart telemt && systemctl is-active --quiet telemt && ok 'Telemt перезапущен' || fail 'Telemt не запущен';;
  *) usage; exit 2;;
esac
