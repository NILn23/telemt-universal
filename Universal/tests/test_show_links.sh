#!/usr/bin/env bash
set -Eeuo pipefail

tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

cat >"$tmp_dir/telemt.toml" <<'EOF'
[access.users]
alice = "00000000000000000000000000000000"
bob_test = "abcdef0123456789abcdef0123456789"
EOF

# Regression: the former Bash interval expression did not match a valid 32-hex secret.
line='alice = "00000000000000000000000000000000"'
if [[ "$line" =~ ^[[:space:]]*([A-Za-z0-9_-]+)[[:space:]]*=[[:space:]]*"([0-9a-fA-F]{32})"[[:space:]]*$ ]]; then
  echo 'FAIL: legacy Bash regex unexpectedly matched'
  exit 1
fi

python3 - "$tmp_dir/telemt.toml" <<'PY'
import re
import sys
import tomllib

with open(sys.argv[1], "rb") as stream:
    users = tomllib.load(stream)["access"]["users"]
assert len(users) == 2
name_re = re.compile(r"^[A-Za-z0-9_-]+$")
secret_re = re.compile(r"^[0-9a-fA-F]{32}$")
assert all(name_re.fullmatch(name) and secret_re.fullmatch(secret)
           for name, secret in users.items())
domain = "test.example.invalid"
domain_hex = domain.encode("ascii").hex()
links = [f"tg://proxy?server={domain}&port=443&secret=ee{secret}{domain_hex}"
         for secret in users.values()]
assert len(links) == 2
assert all(link.startswith("tg://proxy?server=test.example.invalid&port=443&secret=ee")
           for link in links)
print("PASS synthetic TOML validation and link formatting: users=2")
PY

echo 'PASS legacy Bash regex regression'
