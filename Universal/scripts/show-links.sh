#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib.sh"
DOMAIN=''
CHECK=0
usage() { printf 'Usage: bash show-links.sh --domain DOMAIN [--check]\n'; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; DOMAIN=$2; shift 2 ;;
    --check) CHECK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_domain "$DOMAIN" || die 'invalid domain'
[ -r /etc/telemt/telemt.toml ] || die 'Telemt configuration is missing'
python3 - "$DOMAIN" /etc/telemt/telemt.toml "$CHECK" <<'PY'
import re
import sys
import tomllib

domain, config_path, check_flag = sys.argv[1:]
try:
    with open(config_path, "rb") as stream:
        document = tomllib.load(stream)
    users = document.get("access", {}).get("users", {})
except Exception:
    print("[ERROR] invalid Telemt TOML", file=sys.stderr)
    raise SystemExit(1)

if not isinstance(users, dict):
    print("[ERROR] access.users is not a TOML table", file=sys.stderr)
    raise SystemExit(1)

valid_name = re.compile(r"^[A-Za-z0-9_-]+$")
valid_secret = re.compile(r"^[0-9a-fA-F]{32}$")
valid = [
    (isinstance(name, str) and valid_name.fullmatch(name) is not None)
    and (isinstance(secret, str) and valid_secret.fullmatch(secret) is not None)
    for name, secret in users.items()
]

if not users:
    print("[ERROR] no user secrets found", file=sys.stderr)
    raise SystemExit(1)
if not all(valid):
    print(f"[ERROR] invalid user secret format; users={len(users)}", file=sys.stderr)
    raise SystemExit(1)

if check_flag == "1":
    print(f"[OK] valid user secrets: {len(users)}")
    raise SystemExit(0)

domain_hex = domain.encode("ascii").hex()
for name, secret in users.items():
    print(f"{name}: tg://proxy?server={domain}&port=443&secret=ee{secret}{domain_hex}")
PY
