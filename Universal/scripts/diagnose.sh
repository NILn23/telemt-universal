#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec bash "$SCRIPT_DIR/diagnose_v2.sh" "$@"

DOMAIN=''
usage() { printf 'Использование: diagnose.sh --domain DOMAIN\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; DOMAIN=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) printf '[ERROR] Неизвестный аргумент: %s\n' "$1" >&2; exit 2 ;;
  esac
done
[ -n "$DOMAIN" ] || { usage >&2; exit 2; }

status=0
check() { if "$@"; then printf '[OK] %s\n' "$1"; else printf '[FAIL] %s\n' "$1"; status=1; fi; }
check test -x /usr/local/bin/telemt
check systemctl is-enabled telemt
check systemctl is-active telemt
check systemctl is-active nginx
check systemctl is-active certbot.timer
check test -f /etc/telemt/telemt.toml
check test -f /var/www/telemt-site/index.html
check curl --fail --silent --show-error --max-time 10 "http://$DOMAIN/"
if command -v ufw >/dev/null 2>&1; then check ufw status; fi
if sysctl net.ipv4.tcp_congestion_control 2>/dev/null | grep -q bbr; then printf '[OK] BBR активен\n'; else printf '[WARN] BBR не подтверждён\n'; fi
if tc qdisc show dev "$(ip route show default | awk 'NR==1 {print $5}')" 2>/dev/null | grep -q fq; then printf '[OK] FQ активен\n'; else printf '[WARN] FQ не подтверждён\n'; fi
exit "$status"
