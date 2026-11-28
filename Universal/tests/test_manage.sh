#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd); tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
cat > "$tmp/telemt.toml" <<'EOF'
[general]
use_middle_proxy = true
[access.users]
user1 = "0123456789abcdef0123456789abcdef"
user2 = "fedcba9876543210fedcba9876543210"
EOF
list=$(python3 "$ROOT/scripts/user_manage.py" list --config "$tmp/telemt.toml"); [[ "$list" == *'USERS=2'* && "$list" == *'NAMES=user1,user2'* ]]
candidate=$(python3 "$ROOT/scripts/user_manage.py" add --config "$tmp/telemt.toml" --name temporary | sed -n 's/^TEMP_PATH=//p'); test -s "$candidate"; ! grep -Fq 'temporary' "$tmp/telemt.toml"; mv "$candidate" "$tmp/telemt.toml"
list=$(python3 "$ROOT/scripts/user_manage.py" list --config "$tmp/telemt.toml"); [[ "$list" == *'USERS=3'* && "$list" == *'temporary'* ]]
candidate=$(python3 "$ROOT/scripts/user_manage.py" remove --config "$tmp/telemt.toml" --name temporary | sed -n 's/^TEMP_PATH=//p'); mv "$candidate" "$tmp/telemt.toml"
one="$tmp/one.toml"; printf '%s\n' '[access.users]' 'only = "0123456789abcdef0123456789abcdef"' > "$one"
if python3 "$ROOT/scripts/user_manage.py" remove --config "$one" --name only >/dev/null 2>&1; then echo 'FAIL last-user-policy'; exit 1; fi
python3 "$ROOT/scripts/telemt_update.py" self-test | grep -Fxq 'SYNTHETIC_UPDATE_REPLACEMENT=ok'
python3 "$ROOT/scripts/telemt_update.py" self-test | grep -Fxq 'SYNTHETIC_UPDATE_ROLLBACK=ok'
if bash "$ROOT/scripts/manage.sh" updates telemt-apply >/dev/null 2>&1; then echo 'FAIL update-confirmation'; exit 1; fi
if bash "$ROOT/scripts/manage.sh" telemt-rollback --version 3.5.17 >/dev/null 2>&1; then echo 'FAIL rollback-confirmation'; exit 1; fi
printf 'MANAGE_TESTS_PASSED\n'
