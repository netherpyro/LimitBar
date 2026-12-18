#!/usr/bin/env python3
"""Copy Claude subscription usage credentials out of Keychain without printing them."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def keychain_service(profile: str) -> str:
    if profile == "main":
        return "Claude Code-credentials"
    config_dir = os.path.normpath(os.path.expanduser("~/.claude-alt"))
    suffix = hashlib.sha256(config_dir.encode()).hexdigest()[:8]
    return f"Claude Code-credentials-{suffix}"


def validate_credentials(data: bytes) -> None:
    root = json.loads(data)
    oauth = root.get("claudeAiOauth")
    if not isinstance(oauth, dict):
        raise SystemExit("Claude credentials do not contain claudeAiOauth")
    for key in ("accessToken", "refreshToken"):
        if not isinstance(oauth.get(key), str) or not oauth[key]:
            raise SystemExit(f"Claude credentials do not contain {key}")
    scopes = oauth.get("scopes")
    if not isinstance(scopes, list) or "user:profile" not in scopes:
        raise SystemExit("Claude credentials do not contain user:profile scope")


def read_keychain(service: str) -> bytes:
    result = subprocess.run(
        ["/usr/bin/security", "find-generic-password", "-s", service, "-w"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(
            f"Could not read Keychain service {service} (status {result.returncode})"
        )
    return result.stdout.rstrip(b"\n")


def write_private_file(path: Path, data: bytes) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    descriptor, temporary = tempfile.mkstemp(
        dir=path.parent,
        prefix=f".{path.name}.",
    )
    temporary_path = Path(temporary)
    try:
        os.fchmod(descriptor, 0o600)
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary_path, path)
        os.chmod(path, 0o600)
    finally:
        temporary_path.unlink(missing_ok=True)


def delete_keychain(service: str) -> None:
    result = subprocess.run(
        ["/usr/bin/security", "delete-generic-password", "-s", service],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(
            f"Credentials were installed, but Keychain cleanup failed for {service} "
            f"(status {result.returncode})"
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--profile", choices=("main", "alt"), required=True)
    parser.add_argument("--delete-keychain", action="store_true")
    arguments = parser.parse_args()

    service = keychain_service(arguments.profile)
    data = read_keychain(service)
    validate_credentials(data)
    destination = Path.home() / "Library/Application Support/LimitBar/Credentials" / (
        f"claude-{arguments.profile}-usage-oauth.json"
    )
    write_private_file(destination, data)
    if arguments.delete_keychain:
        delete_keychain(service)

    print(
        json.dumps(
            {
                "ok": True,
                "profile": arguments.profile,
                "path": str(destination),
                "keychain_deleted": arguments.delete_keychain,
            }
        )
    )


if __name__ == "__main__":
    main()
