#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
pass() { printf 'PASS %s\n' "$1"; }
for script in "$ROOT"/scripts/*.sh "$ROOT"/tests/*.sh; do bash -n "$script" || exit 1; done
python3 -m py_compile "$ROOT/scripts/user_manage.py" "$ROOT/scripts/telemt_update.py"
pass syntax
if grep -Fq "max_connections = 1000" "$ROOT/scripts/install_v2.sh" && grep -Fq "import tomllib" "$ROOT/scripts/install_v2.sh"; then pass production-template; else echo 'FAIL production-template'; exit 1; fi
if bash "$ROOT/scripts/install.sh" --help >/dev/null && bash "$ROOT/scripts/preflight.sh" --help >/dev/null && bash "$ROOT/scripts/diagnose.sh" --help >/dev/null; then pass help; else exit 1; fi
if bash "$ROOT/scripts/install.sh" --domain invalid --users 1 --public-ip 203.0.113.10 --dry-run >/dev/null 2>&1; then echo 'FAIL invalid-domain'; exit 1; else pass invalid-domain; fi
if bash "$ROOT/scripts/install.sh" --domain example.org --users 0 --public-ip 203.0.113.10 --dry-run >/dev/null 2>&1; then echo 'FAIL invalid-users'; exit 1; else pass invalid-users; fi
if grep -R -nE 'AGE-SECRET-KEY-|BEGIN .*PRIVATE KEY|ssh-(rsa|ed25519) [A-Za-z0-9+/=]+' "$ROOT/scripts" "$ROOT/config" "$ROOT/docs" --exclude='test_universal.sh'; then echo 'FAIL secret-pattern'; exit 1; else pass no-secret-patterns; fi
if python3 "$ROOT/scripts/telemt_update.py" self-test | grep -Fxq 'SYNTHETIC_UPDATE_ROLLBACK=ok'; then pass synthetic-update-rollback; else exit 1; fi
printf 'UNIVERSAL_TESTS_PASSED\n'
