#!/usr/bin/env bash
set -Eeuo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp -- "$ROOT/scripts/setup.sh" "$tmp/setup.sh"
cp -- "$ROOT/scripts/lib.sh" "$tmp/lib.sh"
cat > "$tmp/bootstrap.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$BOOTSTRAP_LOG"
EOF
cat > "$tmp/install.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$INSTALL_LOG"
EOF
chmod 0755 "$tmp/bootstrap.sh" "$tmp/install.sh"

export BOOTSTRAP_LOG="$tmp/bootstrap.args"
export INSTALL_LOG="$tmp/install.args"
printf 'INSTALL\nUFW\n' | bash "$tmp/setup.sh" --domain example.test --users 2 --public-ip 192.0.2.10 --ssh-port 2222

grep -F -- '--domain example.test --users 2 --public-ip 192.0.2.10 --ssh-port 2222 --install --yes' "$BOOTSTRAP_LOG" >/dev/null
grep -F -- '--domain example.test --users 2 --public-ip 192.0.2.10 --ssh-port 2222 --confirm-ssh-firewall --yes' "$INSTALL_LOG" >/dev/null
printf 'setup argument forwarding: PASS\n'
