#!/usr/bin/env python3
"""Проверка и безопасная замена Telemt; реальное обновление вызывается явно."""
from __future__ import annotations
import argparse, hashlib, json, os, re, shutil, stat, subprocess, sys, tarfile, tempfile, time, urllib.request
from pathlib import Path

REPO = "https://api.github.com/repos/telemt/telemt/releases/latest"
ASSET = "telemt-x86_64-linux-gnu.tar.gz"
CONFIRMED_VERSION = "3.5.17"
VERSION = re.compile(r"^v?[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)?$")

def fail(msg: str) -> None:
    print(f"ERROR={msg}", file=sys.stderr); raise SystemExit(1)

def version_from_output(output: str) -> str | None:
    match = re.search(r"(?:^|[^0-9])v?([0-9]+\.[0-9]+\.[0-9]+)(?:[^0-9]|$)", output)
    return match.group(1) if match else None

def run_version(path: Path, timeout: float = 10) -> str | None:
    try:
        result = subprocess.run([str(path), "--version"], capture_output=True, text=True, timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return version_from_output((result.stdout or "") + "\n" + (result.stderr or "")) if result.returncode == 0 else None

def release() -> dict:
    request = urllib.request.Request(REPO, headers={"User-Agent": "telemt-universal"})
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.load(response)
    except Exception:
        fail("release-metadata-unavailable")
    if data.get("prerelease") or data.get("draft"):
        fail("latest-release-is-not-stable")
    asset = next((a for a in data.get("assets", []) if a.get("name") == ASSET), None)
    digest = asset.get("digest", "") if asset else ""
    if not asset or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        fail("official-asset-or-sha256-unavailable")
    tag = str(data.get("tag_name", ""))
    if not VERSION.fullmatch(tag): fail("release-version-invalid")
    return {"version": tag.lstrip("v"), "asset": ASSET, "url": asset["browser_download_url"], "sha256": digest[7:]}

def check() -> int:
    data = release()
    current = "unknown"
    try:
        current = run_version(Path("/usr/local/bin/telemt")) or "unknown"
    except Exception: pass
    print(f"CURRENT={current}"); print(f"AVAILABLE={data['version']}"); print(f"ASSET={data['asset']}"); print(f"SHA256={data['sha256']}")
    print("UP_TO_DATE=" + ("yes" if current == data["version"] else "no"))
    return 0

def safe_extract(archive: Path, directory: Path) -> Path:
    with tarfile.open(archive, "r:gz") as tar:
        members = tar.getmembers()
        for member in members:
            name = member.name
            if name.startswith("/") or ".." in Path(name).parts or not member.isfile():
                fail("unsafe-release-archive")
        candidates = [m for m in members if Path(m.name).name == "telemt" and (m.mode & stat.S_IXUSR)]
        if len(candidates) != 1: fail("release-binary-not-unique")
        tar.extractall(directory, filter="data")
        candidate = directory / candidates[0].name
    try:
        header = candidate.read_bytes()[:20]
    except OSError:
        fail("candidate-not-readable")
    if len(header) < 20 or header[:4] != b"\x7fELF" or header[4] != 2 or header[5] != 1 or header[18:20] != b">\x00":
        fail("candidate-architecture-is-not-x86-64")
    return candidate

def download_candidate(data: dict, directory: Path) -> Path:
    archive = directory / ASSET
    request = urllib.request.Request(data["url"], headers={"User-Agent": "telemt-universal"})
    try:
        with urllib.request.urlopen(request, timeout=60) as source, archive.open("wb") as target:
            shutil.copyfileobj(source, target, length=1024 * 1024)
    except Exception: fail("asset-download-failed")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if digest != data["sha256"]: fail("asset-sha256-mismatch")
    extracted = directory / "extract"; extracted.mkdir()
    candidate = safe_extract(archive, extracted)
    if run_version(candidate) != data["version"]: fail("candidate-version-does-not-match-release")
    if data["version"] != CONFIRMED_VERSION: fail("compatibility-not-confirmed-for-release")
    return candidate

def service_stable(checker, checks: int = 3, delay: float = 1.0) -> bool:
    for index in range(checks):
        try:
            if not checker(): return False
        except Exception: return False
        if index + 1 < checks: time.sleep(delay)
    return True

def atomic_replace(target: Path, candidate: Path) -> None:
    temporary = target.with_name(f".{target.name}.new.{os.getpid()}")
    try:
        shutil.copy2(candidate, temporary); os.chmod(temporary, 0o755); os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)

def system_restart() -> bool:
    try: return subprocess.run(["systemctl", "restart", "telemt"], timeout=30, check=False).returncode == 0
    except (OSError, subprocess.TimeoutExpired): return False

def system_checker() -> bool:
    try: return subprocess.run(["systemctl", "is-active", "--quiet", "telemt"], timeout=10, check=False).returncode == 0
    except (OSError, subprocess.TimeoutExpired): return False

def transactional_replace(target: Path, candidate: Path, backup: Path, restart, checker) -> bool:
    shutil.copy2(target, backup); atomic_replace(target, candidate)
    try:
        if not restart() or not service_stable(checker): raise RuntimeError("service-not-stable")
        return True
    except Exception:
        atomic_replace(target, backup); restart()
        if not service_stable(checker): fail("rollback-service-not-stable")
        return False

def apply_latest() -> int:
    if os.geteuid() != 0: fail("root-required")
    data = release(); current = run_version(Path("/usr/local/bin/telemt"))
    if current == data["version"]:
        print(f"UP_TO_DATE={current}"); return 0
    if data["version"] != CONFIRMED_VERSION: fail("compatibility-not-confirmed-for-release")
    root = Path("/usr/local/bin"); state = Path("/var/lib/telemt-universal/telemt-versions"); state.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="telemt-update-") as tmp:
        candidate = download_candidate(data, Path(tmp))
        if run_version(candidate) != data["version"]: fail("candidate-does-not-start")
        old = root / "telemt"
        backup = state / f"telemt.{current or 'unknown'}.{os.getpid()}"
        if not old.exists() or not transactional_replace(old, candidate, backup, system_restart, system_checker): fail("telemt-update-rolled-back")
    print(f"UPDATED={data['version']}"); return 0

def rollback(version: str) -> int:
    if os.geteuid() != 0: fail("root-required")
    if not VERSION.fullmatch(version): fail("invalid-version")
    wanted = version.lstrip("v"); candidates = [p for p in Path("/var/lib/telemt-universal/telemt-versions").glob(f"telemt.{wanted}.*") if p.is_file() and run_version(p) == wanted]
    if len(candidates) != 1: fail("rollback-version-not-found-or-ambiguous")
    target = Path("/usr/local/bin/telemt")
    with tempfile.TemporaryDirectory(prefix="telemt-rollback-") as tmp:
        previous = Path(tmp) / "previous"
        if not target.is_file(): fail("current-binary-not-found")
        if not transactional_replace(target, candidates[0], previous, system_restart, system_checker): fail("rollback-start-failed")
        if run_version(target) != wanted or not system_checker(): fail("rollback-version-or-service-check-failed")
    print(f"ROLLED_BACK={wanted}"); return 0

def self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="telemt-update-test-") as tmp:
        root = Path(tmp); target=root/"telemt"; candidate=root/"candidate"; backup=root/"backup"; target.write_text("old\n", encoding="utf-8"); candidate.write_text("new\n", encoding="utf-8")
        running=[True]; failure_phase=[False]
        def restart_ok():
            if failure_phase[0]: running[0]=False; failure_phase[0]=False
            else: running[0]=True
            return True
        def check(): return running[0]
        if not transactional_replace(target, candidate, backup, restart_ok, check) or target.read_text() != "new\n": fail("synthetic-success-replacement-failed")
        failing=root/"failing"; failing.write_text("broken\n", encoding="utf-8"); failure_phase[0]=True
        if transactional_replace(target, failing, backup, restart_ok, check): fail("synthetic-failure-was-accepted")
        running[0]=True
        if target.read_text() != "new\n" or not service_stable(check, checks=1): fail("synthetic-rollback-failed")
        print("SYNTHETIC_UPDATE_REPLACEMENT=ok"); print("SYNTHETIC_UPDATE_ROLLBACK=ok"); return 0

def main() -> int:
    p = argparse.ArgumentParser(); sub = p.add_subparsers(dest="command", required=True)
    sub.add_parser("check"); sub.add_parser("apply-latest"); rb = sub.add_parser("rollback"); rb.add_argument("--version", required=True); sub.add_parser("self-test")
    a = p.parse_args(); return {"check": check, "apply-latest": apply_latest, "rollback": lambda: rollback(a.version), "self-test": self_test}[a.command]()
if __name__ == "__main__": main()
