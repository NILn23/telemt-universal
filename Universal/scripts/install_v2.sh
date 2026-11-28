#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
. "$SCRIPT_DIR/lib.sh"
. "$ROOT_DIR/config/versions.env"
DOMAIN=''; USERS=''; PUBLIC_IP=''; SSH_PORT=22; DRY_RUN=0; YES=0; CONFIRM_SSH_FIREWALL=0
usage() { printf 'Usage: bash install.sh --domain DOMAIN --users COUNT --public-ip IPv4 [--ssh-port PORT] [--confirm-ssh-firewall] [--dry-run] [--yes]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || die '--domain requires value'; DOMAIN=$2; shift 2 ;;
    --users) [ "$#" -ge 2 ] || die '--users requires value'; USERS=$2; shift 2 ;;
    --public-ip) [ "$#" -ge 2 ] || die '--public-ip requires value'; PUBLIC_IP=$2; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || die '--ssh-port requires value'; SSH_PORT=$2; shift 2 ;;
    --confirm-ssh-firewall) CONFIRM_SSH_FIREWALL=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_domain "$DOMAIN" || die 'invalid domain'; valid_users "$USERS" || die 'users must be 1..100'
valid_port "$SSH_PORT" || die 'invalid SSH port'; [ -n "$PUBLIC_IP" ] || die '--public-ip required'; valid_ipv4 "$PUBLIC_IP" || die 'invalid public IPv4'
bash "$SCRIPT_DIR/preflight_v2.sh" --domain "$DOMAIN" --users "$USERS" --public-ip "$PUBLIC_IP" --ssh-port "$SSH_PORT" --check-only
[ "$DRY_RUN" -eq 1 ] && { say 'Dry-run complete; no changes made'; exit 0; }
[ "$YES" -eq 1 ] || die 'use --yes to permit changes'
[ "$CONFIRM_SSH_FIREWALL" -eq 1 ] || die 'UFW requires --confirm-ssh-firewall'
[ "$(id -u)" -eq 0 ] || die 'run as root'
for existing in /etc/telemt /etc/systemd/system/telemt.service /etc/nginx/sites-available/telemt-site /etc/nginx/sites-enabled/telemt-site /var/www/telemt-site /usr/local/bin/telemt /usr/local/bin/telemt-menu /usr/local/lib/telemt-universal; do
  if [ -e "$existing" ] || [ -L "$existing" ]; then
    case "$existing" in
      /etc/telemt|/var/www/telemt-site)
        [ -d "$existing" ] && [ -z "$(find "$existing" -mindepth 1 -print -quit)" ] || die "existing non-empty path; no overwrite: $existing"
        ;;
      *) die "existing path; no overwrite: $existing" ;;
    esac
  fi
done
for command_name in curl sha256sum mktemp install tar od tr sed; do need_cmd "$command_name"; done
tmp=$(mktemp -d); cleanup() { rm -rf -- "$tmp"; }; trap cleanup EXIT
download="$tmp/telemt.tar.gz"
curl --fail --location --proto '=https' --tlsv1.2 --silent --show-error --output "$download" "$TELEMT_URL"
printf '%s  %s\n' "$TELEMT_SHA256_X86_64" "$download" | sha256sum --check --status || die 'Telemt SHA-256 mismatch before system changes'
archive_dir="$tmp/telemt-archive"
mkdir -m 0700 "$archive_dir"
tar -tzf "$download" >/dev/null || die 'Telemt archive is not a valid gzip tar archive'
while IFS= read -r archive_entry; do
  case "$archive_entry" in
    /*|../*|*/../*|*/..|*"//"*) die 'unsafe path in Telemt archive' ;;
  esac
done < <(tar -tzf "$download")
tar -xzf "$download" -C "$archive_dir"
binary_candidates=$(find "$archive_dir" -type f -name telemt -perm -u+x -print)
[ "$(printf '%s\n' "$binary_candidates" | sed '/^$/d' | wc -l)" -eq 1 ] || die 'Telemt archive must contain exactly one executable telemt binary'
binary_source=$binary_candidates
elf_header=$(od -An -tx1 -N5 "$binary_source" | tr -d ' \n')
[ "$elf_header" = '7f454c4602' ] || die 'Telemt binary is not ELF64'
version_output=$($binary_source --version 2>&1) || die 'Telemt binary failed to run before system changes'
printf '%s\n' "$version_output" | grep -Fq "$TELEMT_VERSION" || die 'Telemt binary version does not match the pinned release'
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
DEBIAN_FRONTEND=noninteractive apt-get install -y nginx certbot openssl curl ca-certificates ufw iproute2 python3 fail2ban rsyslog logrotate unattended-upgrades
bash "$SCRIPT_DIR/maintenance.sh" --ssh-port "$SSH_PORT"
python3 -c 'import tomllib' || die 'Python 3 tomllib is unavailable'
id telemt >/dev/null 2>&1 || useradd --system --home-dir /var/lib/telemt --create-home --shell /usr/sbin/nologin telemt
install -d -o telemt -g telemt -m 0750 /var/lib/telemt /var/lib/telemt/tlsfront
install -d -o root -g telemt -m 0750 /etc/telemt
install -d -o root -g root -m 0755 /var/www/telemt-site
install -o root -g root -m 0755 "$binary_source" /usr/local/bin/telemt
/usr/local/bin/telemt --version >/dev/null 2>&1 || die 'Telemt binary failed to run'
secret_file="$tmp/secrets"; : > "$secret_file"; chmod 0600 "$secret_file"
for user_number in $(seq 1 "$USERS"); do printf 'user%d=%s\n' "$user_number" "$(openssl rand -hex 16)" >> "$secret_file"; done
config_tmp="$tmp/telemt.toml"
{
  printf '%s\n' '[general]' 'use_middle_proxy = true' 'log_level = "normal"' '' '[general.modes]' 'classic = false' 'secure = false' 'tls = true' '' '[general.links]' 'show = []' '' '[server]' 'port = 443' 'max_connections = 1000' '' '[server.api]' 'enabled = false' 'listen = "127.0.0.1:9091"' 'whitelist = ["127.0.0.1/32"]' '' '[censorship]'
  printf 'tls_domain = "%s"\nmask = true\nmask_host = "127.0.0.1"\nmask_port = 8443\ntls_emulation = true\ntls_front_dir = "tlsfront"\n\n[access.users]\n' "$(escape_toml "$DOMAIN")"
  while IFS='=' read -r name secret; do printf '%s = "%s"\n' "$name" "$secret"; done < "$secret_file"
} > "$config_tmp"
install -o root -g telemt -m 0640 "$config_tmp" /etc/telemt/telemt.toml
cat > /var/www/telemt-site/index.html <<'EOF'
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Welcome</title></head><body><h1>Welcome</h1></body></html>
EOF
chmod 0644 /var/www/telemt-site/index.html
cat > /etc/nginx/sites-available/telemt-site <<EOF
server {
    listen 80;
    server_name $DOMAIN;
    root /var/www/telemt-site;
    location /.well-known/acme-challenge/ { try_files \$uri =404; }
    location / { try_files \$uri \$uri/ =404; }
}
EOF
ln -s /etc/nginx/sites-available/telemt-site /etc/nginx/sites-enabled/telemt-site
nginx -t
cat > /etc/systemd/system/telemt.service <<'EOF'
[Unit]
Description=Telemt MTProto proxy
After=network-online.target
Wants=network-online.target
[Service]
User=telemt
Group=telemt
WorkingDirectory=/var/lib/telemt
ExecStart=/usr/local/bin/telemt /etc/telemt/telemt.toml
Restart=on-failure
NoNewPrivileges=true
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
PrivateTmp=true
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload; systemctl enable telemt nginx
mapfile -t ssh_listeners_after_download < <(ss -H -ltn "sport = :$SSH_PORT")
[ "${#ssh_listeners_after_download[@]}" -gt 0 ] || die 'SSH listener disappeared; UFW unchanged'
ufw allow "$SSH_PORT/tcp"; ufw allow 80/tcp; ufw allow 443/tcp; ufw --force enable
modprobe tcp_bbr 2>/dev/null || true
sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null || die 'BBR unsupported'
sysctl -w net.core.default_qdisc=fq >/dev/null || die 'FQ unsupported'
[ ! -e /etc/sysctl.d/99-telemt-universal.conf ] || die 'sysctl policy exists; refusing overwrite'
cat > /etc/sysctl.d/99-telemt-universal.conf <<'EOF'
net.ipv4.tcp_congestion_control=bbr
net.core.default_qdisc=fq
EOF
sysctl --system >/dev/null
sysctl net.ipv4.tcp_congestion_control | grep -q bbr || die 'BBR verification failed'
sysctl net.core.default_qdisc | awk '$3 == "fq" {found=1} END {exit !found}' || die 'FQ verification failed'
systemctl enable --now nginx
nginx -t
systemctl reload nginx
certbot certonly --webroot -w /var/www/telemt-site -d "$DOMAIN" --non-interactive --agree-tos --register-unsafely-without-email
cat > /etc/nginx/sites-available/telemt-site <<EOF
server {
    listen 80;
    server_name $DOMAIN;
    root /var/www/telemt-site;
    location /.well-known/acme-challenge/ { try_files \$uri =404; }
    location / { try_files \$uri \$uri/ =404; }
}
server {
    listen 127.0.0.1:8443 ssl;
    server_name $DOMAIN;
    root /var/www/telemt-site;
    ssl_certificate /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    location / { try_files \$uri \$uri/ =404; }
}
EOF
hook=/etc/letsencrypt/renewal-hooks/deploy/telemt-universal-nginx-reload
if [ -e "$hook" ] || [ -L "$hook" ]; then die "Certbot deploy hook exists; refusing overwrite: $hook"; fi
install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
cat > "$hook" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
/usr/sbin/nginx -t
/bin/systemctl reload nginx
EOF
chmod 0755 "$hook"
nginx -t; systemctl reload nginx; systemctl enable --now certbot.timer
systemctl start telemt
systemctl is-active --quiet telemt || die 'Telemt failed to start'
systemctl is-active --quiet nginx || die 'Nginx failed to start'
say 'Installation complete; use bash scripts/diagnose.sh and bash scripts/show-links.sh'

menu_dir=/usr/local/lib/telemt-universal
if [ -e "$menu_dir" ]; then die "Permanent Universal directory already exists; refusing overwrite: $menu_dir"; fi
install -d -o root -g root -m 0755 "$menu_dir/scripts" "$menu_dir/config"
for menu_file in "$SCRIPT_DIR"/*.sh "$SCRIPT_DIR"/*.py; do
  install -o root -g root -m 0644 "$menu_file" "$menu_dir/scripts/$(basename "$menu_file")"
done
install -o root -g root -m 0644 "$ROOT_DIR/config/versions.env" "$menu_dir/config/versions.env"
cat > /usr/local/bin/telemt-menu <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
exec bash /usr/local/lib/telemt-universal/scripts/manage.sh "$@"
EOF
chown root:root /usr/local/bin/telemt-menu
chmod 0755 /usr/local/bin/telemt-menu
say 'Постоянная команда установлена: telemt-menu'
