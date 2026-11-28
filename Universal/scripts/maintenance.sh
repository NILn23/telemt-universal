#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib.sh"

SSH_PORT=22
INSTALL_PACKAGES=0
usage() { printf 'Usage: bash maintenance.sh --ssh-port PORT [--install-packages]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --ssh-port) [ "$#" -ge 2 ] || die '--ssh-port requires value'; SSH_PORT=$2; shift 2 ;;
    --install-packages) INSTALL_PACKAGES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_port "$SSH_PORT" || die 'invalid SSH port'
is_root || die 'run as root'

packages=(fail2ban rsyslog logrotate unattended-upgrades)
missing=()
for package_name in "${packages[@]}"; do
  dpkg-query -W -f='${Status}' "$package_name" 2>/dev/null | grep -Fqx 'install ok installed' || missing+=("$package_name")
done
if [ "${#missing[@]}" -gt 0 ]; then
  [ "$INSTALL_PACKAGES" -eq 1 ] || die "missing packages; rerun with --install-packages: ${missing[*]}"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y "${missing[@]}"
fi
for command_name in systemctl install mktemp rsyslogd logrotate fail2ban-client; do need_cmd "$command_name"; done

write_managed() {
  local target=$1 mode=$2 temporary
  temporary=$(mktemp)
  trap 'rm -f -- "$temporary"' RETURN
  cat > "$temporary"
  install -o root -g root -m "$mode" "$temporary" "$target"
  rm -f -- "$temporary"
  trap - RETURN
}

install -d -o root -g root -m 0755 /etc/fail2ban/jail.d /etc/systemd/journald.conf.d
write_managed /etc/fail2ban/jail.d/99-sshd.local 0644 <<EOF
[sshd]
enabled = true
backend = systemd
port = $SSH_PORT
banaction = iptables-multiport
maxretry = 5
findtime = 10m
bantime = 1h
bantime.increment = true
bantime.maxtime = 7d
EOF

write_managed /etc/systemd/journald.conf.d/99-telemt-universal.conf 0644 <<'EOF'
[Journal]
SystemMaxUse=200M
RuntimeMaxUse=50M
MaxRetentionSec=14day
EOF

install -d -o root -g root -m 0755 /etc/rsyslog.d
write_managed /etc/rsyslog.d/10-telemt-stop.conf 0644 <<'EOF'
if $programname == 'telemt' then stop
EOF

# The package already owns this single rule. Manage it in place instead of
# adding a second rule that would rotate the same rsyslog files twice.
write_managed /etc/logrotate.d/rsyslog 0644 <<'EOF'
/var/log/syslog
/var/log/mail.log
/var/log/kern.log
/var/log/auth.log
/var/log/user.log
/var/log/cron.log
{
	daily
	rotate 7
	maxsize 50M
	missingok
	notifempty
	compress
	delaycompress
	sharedscripts
	postrotate
		/usr/lib/rsyslog/rsyslog-rotate
	endscript
}
EOF

write_managed /etc/apt/apt.conf.d/52telemt-universal-unattended 0644 <<'EOF'
Unattended-Upgrade::Allowed-Origins {
  "${distro_id}:${distro_codename}-security";
};
Unattended-Upgrade::Automatic-Reboot "false";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# Ubuntu's package template also allows the base release pocket. Keep a
# recoverable copy outside apt.conf.d and remove only that non-security entry;
# security and ESM security origins remain available.
apt_policy=/etc/apt/apt.conf.d/50unattended-upgrades
if [ -f "$apt_policy" ]; then
  install -d -o root -g root -m 0750 /var/lib/telemt-universal/originals
  [ -e /var/lib/telemt-universal/originals/50unattended-upgrades ] || cp -a -- "$apt_policy" /var/lib/telemt-universal/originals/50unattended-upgrades
  filtered=$(mktemp)
  awk '!($0 ~ /^[[:space:]]*"\$\{distro_id\}:\$\{distro_codename\}";[[:space:]]*$/)' "$apt_policy" > "$filtered"
  install -o root -g root -m 0644 "$filtered" "$apt_policy"
  rm -f -- "$filtered"
fi

rsyslogd -N1 >/dev/null
fail2ban-client -t >/dev/null
logrotate -d /etc/logrotate.conf >/dev/null 2>&1
systemctl daemon-reload
systemctl restart systemd-journald
systemctl enable rsyslog fail2ban
systemctl restart rsyslog
systemctl restart fail2ban
systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
fail2ban-client ping >/dev/null
fail2ban-client status sshd >/dev/null
[ "$(fail2ban-client get sshd maxretry)" = "5" ] || die 'Fail2ban maxretry validation failed'
[ "$(fail2ban-client get sshd findtime)" = "600" ] || die 'Fail2ban findtime validation failed'
[ "$(fail2ban-client get sshd bantime)" = "3600" ] || die 'Fail2ban bantime validation failed'
[ "$(fail2ban-client get sshd bantime.increment)" = "True" ] || die 'Fail2ban bantime.increment validation failed'
[ "$(fail2ban-client get sshd bantime.maxtime)" = "604800" ] || die 'Fail2ban bantime.maxtime validation failed'
apt-config dump | awk '$1 == "Unattended-Upgrade::Automatic-Reboot" && $2 ~ /"false"/ {found=1} END {exit !found}' || die 'unattended-upgrades reboot policy validation failed'
apt-config dump | awk '$1 == "Unattended-Upgrade::Allowed-Origins::" && $2 ~ /security/ {found=1} END {exit !found}' || die 'unattended-upgrades security origin validation failed'
if apt-config dump | awk '$1 == "Unattended-Upgrade::Allowed-Origins::" && $2 != "\"\"" && $2 !~ /security/ {bad=1} END {exit bad}'; then :; else die 'unattended-upgrades allows a non-security origin'; fi
apt-config dump | awk '$1 == "APT::Periodic::Unattended-Upgrade" && $2 ~ /"1"/ {found=1} END {exit !found}' || die 'unattended-upgrades timer policy validation failed'
say "Maintenance configuration applied; SSH port=$SSH_PORT"
