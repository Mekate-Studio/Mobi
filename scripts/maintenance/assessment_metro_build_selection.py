"""Index retained Metro archives and selected members of the Gradle ZIP."""

import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import stat
import sys
import zipfile

MAX_ENTRY = 16 * 1024 * 1024
MAX_EXPANDED = 96 * 1024 * 1024
MAX_ENTRIES = 12_000


def identity(data):
    return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def git_blob(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()


def verified_file(path, expected, limit):
    source = Path(path)
    if source.resolve() != source or not source.is_file():
        raise ValueError("retained archive missing or symlinked")
    if not 0 < source.stat().st_size == expected["bytes"] <= limit:
        raise ValueError("retained archive size changed")
    data = source.read_bytes()
    if identity(data) != expected:
        raise ValueError("retained archive digest changed")
    return data


class Inventory:
    def __init__(self, names, blobs):
        self.names = set(names)
        self.blobs = set(blobs)
        self.bytes = 0
        self.entries = 0
        self.matches = []
        self.digest = hashlib.sha256()

    def scan(self, data, prefix="", depth=0):
        if depth > 2:
            raise ValueError("nested archive depth exceeded")
        root = self.record(prefix, data)
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            members = archive.infolist()
            self.entries += len(members)
            if self.entries > MAX_ENTRIES or len({row.filename for row in members}) != len(members):
                raise ValueError("archive entry limit or ambiguous member")
            for member in sorted(members, key=lambda row: row.filename):
                if member.is_dir():
                    continue
                path = PurePosixPath(member.filename)
                self.bytes += member.file_size
                if (path.is_absolute() or ".." in path.parts or "\\" in member.filename
                        or stat.S_ISLNK(member.external_attr >> 16)
                        or member.file_size > MAX_ENTRY or self.bytes > MAX_EXPANDED):
                    raise ValueError("invalid or oversized archive member")
                body = archive.read(member)
                name = f"{prefix}!/{member.filename}"
                if path.suffix.lower() in {".jar", ".zip", ".klib", ".aar"} or body.startswith(b"PK\x03\x04"):
                    self.scan(body, name, depth + 1)
                else:
                    self.record(name, body)
        return root

    def record(self, name, data):
        row = {"path": name, "git_blob": git_blob(data), **identity(data)}
        self.digest.update(json.dumps(row, sort_keys=True).encode() + b"\n")
        if row["git_blob"] in self.blobs or PurePosixPath(name).name in self.names:
            self.matches.append(row)
        return row

    def result(self):
        return {"entries": self.entries, "inventory_sha256": self.digest.hexdigest(), "matches": self.matches}


def inspect(request):
    names, blobs = request["names"], request["blobs"]
    metro = {}
    for name, archive in request["metro"].items():
        inventory = Inventory(names, blobs)
        inventory.scan(verified_file(archive["file"], archive["identity"], 8 * 1024 * 1024), name)
        metro[name] = inventory.result()
    gradle = {}
    distribution = request["gradle"]
    verified = verified_file(distribution["file"], distribution["identity"], 256 * 1024 * 1024)
    with zipfile.ZipFile(io.BytesIO(verified)) as archive:
        members = archive.namelist()
        for name in distribution["members"]:
            if members.count(name) != 1 or archive.getinfo(name).file_size > MAX_ENTRY:
                raise ValueError("missing, ambiguous or oversized Gradle member")
            inventory = Inventory(names, blobs)
            entry = inventory.scan(archive.read(name), name)
            gradle[name] = {"identity": {key: entry[key] for key in ("sha256", "bytes")}, **inventory.result()}
    return {"metro": metro, "gradle": gradle}


if __name__ == "__main__":
    try:
        print(json.dumps(inspect(json.load(sys.stdin))))
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile) as error:
        sys.exit(f"Metro archive evidence refused: {error}")
