#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib.sh"
DOMAIN=''; USERS=''; PUBLIC_IP=''; SSH_PORT=22
usage() { printf 'Usage: bash preflight.sh --domain DOMAIN --users COUNT --public-ip IPv4 [--ssh-port PORT] [--check-only]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || die '--domain requires value'; DOMAIN=$2; shift 2 ;;
    --users) [ "$#" -ge 2 ] || die '--users requires value'; USERS=$2; shift 2 ;;
    --public-ip) [ "$#" -ge 2 ] || die '--public-ip requires value'; PUBLIC_IP=$2; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || die '--ssh-port requires value'; SSH_PORT=$2; shift 2 ;;
    --check-only) shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_domain "$DOMAIN" || die 'invalid domain'
valid_users "$USERS" || die 'users must be 1..100'
valid_port "$SSH_PORT" || die 'invalid SSH port'
[ -n "$PUBLIC_IP" ] || die '--public-ip is required'
valid_ipv4 "$PUBLIC_IP" || die 'invalid public IPv4'
[ -r /etc/os-release ] || die 'missing /etc/os-release'
. /etc/os-release
[ "$ID" = ubuntu ] && [ "$VERSION_ID" = 24.04 ] || die "Ubuntu 24.04 required: $PRETTY_NAME"
[ "$(uname -m)" = x86_64 ] || die 'x86-64 required'
is_root || die 'run as root'
for command_name in apt-get dig grep install ss systemctl uname; do need_cmd "$command_name"; done
if ! dns_a_response=$(dig +time=5 +tries=1 +noall +comments +answer A "$DOMAIN" 2>/dev/null); then
  die 'DNS A query execution failed'
fi
dns_a_status=$(printf '%s\n' "$dns_a_response" | awk '/status:/{gsub(/,/, "", $6); print $6; exit}')
[ "$dns_a_status" = NOERROR ] || die "DNS A query failed: ${dns_a_status:-no response}"
mapfile -t dns_a < <(printf '%s\n' "$dns_a_response" | awk '$4 == "A" {print $5}')
[ "${#dns_a[@]}" -eq 1 ] || die "DNS must contain exactly one A record; found ${#dns_a[@]}"
[ "${dns_a[0]}" = "$PUBLIC_IP" ] || die "DNS A record does not match public IPv4 $PUBLIC_IP"
if ! dns_aaaa_response=$(dig +time=5 +tries=1 +noall +comments +answer AAAA "$DOMAIN" 2>/dev/null); then
  die 'DNS AAAA query execution failed'
fi
dns_aaaa_status=$(printf '%s\n' "$dns_aaaa_response" | awk '/status:/{gsub(/,/, "", $6); print $6; exit}')
[ "$dns_aaaa_status" = NOERROR ] || die "DNS AAAA query failed: ${dns_aaaa_status:-no response}"
mapfile -t dns_aaaa < <(printf '%s\n' "$dns_aaaa_response" | awk '$4 == "AAAA" {print $5}')
[ "${#dns_aaaa[@]}" -eq 0 ] || die 'DNS contains AAAA records; IPv4-only deployment requires their removal or an explicit IPv6 design'
mapfile -t ssh_listeners < <(ss -H -ltn "sport = :$SSH_PORT")
[ "${#ssh_listeners[@]}" -gt 0 ] || die "SSH listener not found on TCP $SSH_PORT"
mapfile -t occupied_listeners < <(ss -H -ltn '( sport = :80 or sport = :443 or sport = :8443 )')
[ "${#occupied_listeners[@]}" -eq 0 ] || die 'TCP 80, 443 or 8443 is occupied'
for service in telemt nginx; do systemctl is-active --quiet "$service" 2>/dev/null && die "service already active: $service" || true; done
for existing in /etc/telemt /etc/systemd/system/telemt.service /etc/nginx/sites-available/telemt-site /etc/nginx/sites-enabled/telemt-site /var/www/telemt-site; do
  if [ -e "$existing" ] || [ -L "$existing" ]; then warn "existing path; installer will stop: $existing"; fi
done
say "Preflight OK: $DOMAIN, users=$USERS, public IPv4=$PUBLIC_IP, SSH=$SSH_PORT"
