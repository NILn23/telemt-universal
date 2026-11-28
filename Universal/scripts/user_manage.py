#!/usr/bin/env python3
"""Безопасные операции над секцией [access.users] без вывода секретов."""
from __future__ import annotations
import argparse, os, re, secrets, shutil, stat, sys, tempfile
from pathlib import Path
import tomllib

NAME = re.compile(r"^[A-Za-z0-9_-]+$")
SECRET = re.compile(r"^[0-9a-fA-F]{32}$")

def fail(message: str) -> "NoReturn":
    print(f"ERROR={message}", file=sys.stderr)
    raise SystemExit(1)

def load(path: Path) -> tuple[bytes, dict, list[str]]:
    try:
        raw = path.read_bytes()
        data = tomllib.loads(raw.decode("utf-8"))
    except Exception:
        fail("config-invalid-or-unreadable")
    users = data.get("access", {}).get("users", {})
    if not isinstance(users, dict):
        fail("users-section-invalid")
    names = []
    for name, value in users.items():
        if not isinstance(name, str) or not NAME.fullmatch(name) or not isinstance(value, str) or not SECRET.fullmatch(value):
            fail("user-entry-invalid")
        names.append(name)
    return raw, data, names

def users_span(text: str) -> tuple[int, int]:
    match = re.search(r"(?m)^\[access\.users\][ \t]*\r?$", text)
    if not match:
        fail("users-section-missing")
    start = match.end()
    next_section = re.search(r"(?m)^\[[^\n]+\][ \t]*\r?$", text[start:])
    return start, start + next_section.start() if next_section else len(text)

def edit(path: Path, operation: str, name: str | None = None) -> Path:
    raw, data, names = load(path)
    if name is not None and not NAME.fullmatch(name):
        fail("invalid-user-name")
    text = raw.decode("utf-8")
    start, end = users_span(text)
    section = text[start:end]
    line_re = re.compile(rf"(?m)^[ \t]*{re.escape(name or '')}[ \t]*=[^\n]*(?:\n|$)")
    if operation == "add":
        if name in names:
            fail("user-already-exists")
        newline = "\r\n" if "\r\n" in raw.decode("utf-8", "replace") else "\n"
        insertion = f"{name} = \"{secrets.token_hex(16)}\"{newline}"
        replacement = section + ("" if section.endswith(("\n", "\r")) or not section else newline) + insertion
    else:
        if name not in names:
            fail("user-not-found")
        if len(names) <= 1:
            fail("cannot-remove-last-user")
        replacement, count = line_re.subn("", section, count=1)
        if count != 1:
            fail("user-line-not-found")
    candidate_text = text[:start] + replacement + text[end:]
    try:
        tomllib.loads(candidate_text)
    except Exception:
        fail("candidate-config-invalid")
    temp_dir = path.parent
    fd, temp_name = tempfile.mkstemp(prefix="telemt-user-", suffix=".toml", dir=temp_dir)
    os.close(fd)
    candidate = Path(temp_name)
    candidate.write_bytes(candidate_text.encode("utf-8"))
    source_stat = path.stat()
    os.chmod(candidate, stat.S_IMODE(source_stat.st_mode))
    try:
        os.chown(candidate, source_stat.st_uid, source_stat.st_gid)
    except PermissionError:
        pass
    print(f"TEMP_PATH={candidate}")
    return candidate

def main() -> int:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("operation", choices=("list", "add", "remove"))
    parser.add_argument("--config", required=True)
    parser.add_argument("--name")
    args = parser.parse_args()
    path = Path(args.config)
    if not path.is_file():
        fail("config-not-found")
    if args.operation == "list":
        _, _, names = load(path)
        print(f"USERS={len(names)}")
        print("NAMES=" + ",".join(sorted(names)))
        return 0
    edit(path, args.operation, args.name)
    return 0

if __name__ == "__main__":
    main()
