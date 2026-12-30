#!/usr/bin/env python3
"""Seed a disposable Toolchain Maven cache from retained byte identities."""

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import tempfile


MAX_ENTRY_BYTES = 256 * 1024 * 1024
MAX_ENTRIES = 4_000
MAX_MANIFEST_BYTES = 4 * 1024 * 1024
SUFFIXES = {".aar", ".jar", ".klib", ".module", ".pom"}


def retained_entries(manifest):
    with manifest.open("rb") as stream:
        raw = stream.read(MAX_MANIFEST_BYTES + 1)
    if not raw or len(raw) > MAX_MANIFEST_BYTES:
        raise ValueError("retained inventory size is outside the seed bounds")
    rows = json.loads(raw)["rows"]
    if not isinstance(rows, dict) or not 1 <= len(rows) <= MAX_ENTRIES:
        raise ValueError("retained inventory entry count is outside the seed bounds")
    entries = []
    for name, row in sorted(rows.items()):
        path = PurePosixPath(name)
        identity = row["identity"]
        if (path.as_posix() != name or path.is_absolute() or len(path.parts) < 4 or
                ".." in path.parts or path.suffix not in SUFFIXES or
                not re.fullmatch(r"[A-Za-z0-9._+/\-]+", name) or
                type(identity["bytes"]) is not int or not 1 <= identity["bytes"] <= MAX_ENTRY_BYTES or
                not re.fullmatch(r"[a-f0-9]{64}", identity["sha256"])):
            raise ValueError(f"invalid retained Maven identity for {name}")
        if row["state"] in {"present_verified", "staged_verified"}:
            entries.append((path, identity))
    if not entries:
        raise ValueError("retained inventory contains no verified Maven files")
    return hashlib.sha256(raw).hexdigest(), entries


def copy_verified(source, target, identity):
    if source.resolve(strict=True) != source or not source.is_file():
        raise ValueError(f"retained Maven input must be a regular file: {source}")
    sha256, sha512 = hashlib.sha256(), hashlib.sha512()
    size = 0
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.parent.resolve(strict=True) != target.parent:
        raise ValueError(f"symlinked Maven cache directory: {target.parent}")
    with source.open("rb") as reader, tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as staged:
        temporary = Path(staged.name)
        try:
            while chunk := reader.read(1024 * 1024):
                size += len(chunk)
                if size > identity["bytes"]:
                    raise ValueError(f"retained Maven input exceeded its recorded length: {source}")
                sha256.update(chunk)
                sha512.update(chunk)
                staged.write(chunk)
            if {"sha256": sha256.hexdigest(), "bytes": size} != identity:
                raise ValueError(f"retained Maven input did not match its identity: {source}")
            staged.flush()
            temporary.chmod(0o400)
            temporary.replace(target)
        finally:
            temporary.unlink(missing_ok=True)
    checksum = target.with_name(target.name + ".sha512")
    with checksum.open("x", encoding="ascii") as writer:
        writer.write(sha512.hexdigest())
    return sha512.hexdigest()


def seed(manifest, donor, cache):
    manifest_sha, entries = retained_entries(manifest)
    donor = donor.resolve(strict=True)
    if cache.exists() or cache.is_symlink() or cache.parent.resolve(strict=True) != cache.parent:
        raise ValueError("seed destination must be a new directory in its owning cache root")
    seeded = {}
    with tempfile.TemporaryDirectory(prefix="mobi-maven-seed-", dir=cache.parent) as temp:
        staged = Path(temp) / "cache"
        staged.mkdir(mode=0o700)
        for path, identity in entries:
            sha512 = copy_verified(donor / path, staged / path, identity)
            seeded[path.as_posix()] = {**identity, "local_sha512": sha512}
        if cache.exists() or cache.is_symlink():
            raise ValueError("seed destination appeared while verifying the inputs")
        staged.rename(cache)
    return {"schema": 1, "manifest_sha256": manifest_sha, "seeded_files": len(seeded),
            "seeded_bytes": sum(identity["bytes"] for identity in seeded.values()),
            "authority": "local_checksum_derived_from_verified_retained_bytes", "files": seeded}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("donor", type=Path)
    parser.add_argument("disposable_cache", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        result = seed(args.manifest, args.donor, args.disposable_cache.absolute())
    except (OSError, KeyError, TypeError, ValueError) as error:
        parser.exit(2, f"Maven cache seeding refused: {error}\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
