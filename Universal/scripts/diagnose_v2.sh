#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
. "$SCRIPT_DIR/lib.sh"
. "$ROOT_DIR/config/versions.env"
DOMAIN=''; SSH_PORT=22
usage() { printf 'Usage: bash diagnose.sh --domain DOMAIN [--ssh-port PORT]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; DOMAIN=$2; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; SSH_PORT=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_domain "$DOMAIN" || die 'invalid domain'; valid_port "$SSH_PORT" || die 'invalid SSH port'
status=0
check() { if "$@" >/dev/null 2>&1; then printf '[OK] %s\n' "$1"; else printf '[FAIL] %s\n' "$1"; status=1; fi; }
check_listener() { ss -H -ltn "sport = :$1" | awk 'NF {found=1} END {exit !found}'; }
check_ufw_active() { ufw status 2>/dev/null | awk '$0 == "Status: active" {found=1} END {exit !found}'; }
check_ufw_ssh() { ufw status 2>/dev/null | awk -v p="$SSH_PORT" '$1 == p "/tcp" && $2 == "ALLOW" {found=1} END {exit !found}'; }
check_fq() { tc qdisc show dev "$(ip route show default | awk 'NR==1 {print $5}')" 2>/dev/null | awk '$1 == "qdisc" && $2 == "fq" {found=1} END {exit !found}'; }
wait_for_telemt() {
  local deadline=$(( $(date +%s) + 120 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if systemctl is-active --quiet telemt && check_listener 443; then return 0; fi
    sleep 2
  done
  return 1
}
check test -x /usr/local/bin/telemt
if [ -x /usr/local/bin/telemt ]; then
  [ "$(sha256sum /usr/local/bin/telemt | awk '{print $1}')" = "$TELEMT_BINARY_SHA256_X86_64" ] && printf '[OK] Telemt payload SHA-256\n' || { printf '[FAIL] Telemt payload SHA-256\n'; status=1; }
fi
check /usr/local/bin/telemt --version
check systemctl is-enabled telemt; check systemctl is-active telemt; check systemctl is-active nginx; check systemctl is-enabled certbot.timer
if wait_for_telemt; then printf '[OK] Telemt process/listener ready\n'; else printf '[FAIL] Telemt readiness timeout (120s)\n'; status=1; fi
check test -f /etc/telemt/telemt.toml; check test -f /var/www/telemt-site/index.html
check check_listener 80; check check_listener 443; check check_listener 8443
check curl --fail --silent --show-error --max-time 10 "http://$DOMAIN/"
check curl --fail --silent --show-error --max-time 10 --resolve "$DOMAIN:8443:127.0.0.1" "https://$DOMAIN:8443/"
check curl --fail --silent --show-error --max-time 10 "https://$DOMAIN/"
if grep -Eq '^[[:space:]]*use_middle_proxy[[:space:]]*=[[:space:]]*true([[:space:]]*)$' /etc/telemt/telemt.toml; then printf '[OK] Middle Proxy configured\n'; else printf '[FAIL] Middle Proxy not configured\n'; status=1; fi
service_start=$(systemctl show telemt -p ActiveEnterTimestamp --value 2>/dev/null || true)
[ -n "$service_start" ] || service_start='1970-01-01 00:00:00'
fallback_markers=$(journalctl -u telemt --no-pager --since "$service_start" -o cat 2>/dev/null | grep -Eic 'startup_direct_fallback|fast_not_ready_fallback|strict_grace_fallback' || true)
if [ "$fallback_markers" -eq 0 ]; then printf '[OK] no recent Direct-DC fallback marker\n'; else printf '[WARN] Direct-DC fallback marker count=%s\n' "$fallback_markers"; fi
pool_markers=$(journalctl -u telemt --no-pager --since "$service_start" -o cat 2>/dev/null | grep -Eic 'me_runtime_ready|startup_status[=:][[:space:]]*ready' || true)
if [ "$pool_markers" -gt 0 ]; then printf '[OK] Middle Proxy pool readiness marker observed\n'; else printf '[WARN] Middle Proxy pool readiness not exposed; API disabled, no Telegram claim\n'; fi
check test -s "/etc/letsencrypt/live/$DOMAIN/fullchain.pem"; check test -s "/etc/letsencrypt/live/$DOMAIN/privkey.pem"
check python3 -c 'import tomllib'
if systemctl show telemt -p User --value 2>/dev/null | grep -qx telemt && systemctl show telemt -p AmbientCapabilities --value 2>/dev/null | grep -qi cap_net_bind_service; then printf '[OK] non-root bind capability\n'; else printf '[FAIL] non-root bind capability\n'; status=1; fi
if command -v ufw >/dev/null 2>&1; then check check_ufw_active; check check_ufw_ssh; fi
if sysctl net.ipv4.tcp_congestion_control 2>/dev/null | awk '$0 ~ /bbr/ {found=1} END {exit !found}'; then printf '[OK] BBR\n'; else printf '[FAIL] BBR\n'; status=1; fi
if check_fq; then printf '[OK] FQ\n'; else printf '[FAIL] FQ\n'; status=1; fi
check systemctl is-active fail2ban
check systemctl is-active rsyslog
check systemctl is-active apt-daily-upgrade.timer
if apt-config dump 2>/dev/null | awk '$1 == "Unattended-Upgrade::Allowed-Origins::" && $2 != "\"\"" && $2 !~ /security/ {bad=1} END {exit bad}'; then printf '[OK] unattended-upgrades security origins only\n'; else printf '[FAIL] unattended-upgrades includes a non-security origin\n'; status=1; fi
exit "$status"
