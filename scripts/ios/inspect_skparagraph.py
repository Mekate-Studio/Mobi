#!/usr/bin/env python3
"""Verify SkParagraph objects across one selected KLib and the built Mach-O archive."""
import hashlib
import io
import json
import os
import re
import signal
import stat
import struct
import sys
import zipfile

ENTRY = "default/targets/ios_simulator_arm64/included/libskparagraph.a"
MAX_FILE = 256 * 1024 * 1024
MAX_NESTED = 4 * 1024 * 1024
ARM64 = 0x0100000C
MEMBER = re.compile(rb"libskparagraph\.[A-Za-z0-9._+-]{1,120}\.o")


def require(condition):
    if not condition:
        raise ValueError("unproven_skparagraph_archive_members")


def fingerprint(stream, size):
    digest = hashlib.sha256()
    remaining = size
    while remaining:
        block = stream.read(min(remaining, 128 * 1024))
        require(block)
        digest.update(block)
        remaining -= len(block)
    return {"bytes": size, "sha256": digest.hexdigest()}


def arm64_slice(body):
    require(len(body) >= 8 and body[:4] == b"\xca\xfe\xba\xbe")
    slices = struct.unpack_from(">I", body, 4)[0]
    end = 8 + slices * 20
    require(1 <= slices <= 8 and end <= len(body))
    ranges = []
    selected = []
    for cpu, subtype, offset, size, align in struct.iter_unpack(">IIIII", body[8:end]):
        require(size > 0 and end <= offset <= len(body) - size and align <= 16 and offset % (1 << align) == 0)
        ranges.append((offset, offset + size))
        if (cpu, subtype) == (ARM64, 0):
            selected.append((offset, size))
    ranges.sort()
    require(len(selected) == 1 and all(a[1] <= b[0] for a, b in zip(ranges, ranges[1:])))
    offset, size = selected[0]
    return body[offset:offset + size]


def members(stream, size, source=False):
    require(stream.read(8) == b"!<arch>\n")
    result = {}
    index = 0
    while stream.tell() < size:
        start = stream.tell()
        header = stream.read(60)
        require(index < (256 if source else 8192) and len(header) == 60 and header.endswith(b"`\n"))
        raw_size = header[48:58].rstrip()
        require(raw_size.isdigit())
        payload = int(raw_size)
        end = start + 60 + payload + payload % 2
        require(payload > 0 and end <= size)

        name = header[:16].rstrip()
        if name.startswith(b"#1/"):
            require(name[3:].isdigit())
            width = int(name[3:])
            require(0 < width <= min(256, payload))
            name = stream.read(width).rstrip(b"\x00")
            payload -= width
        require(name and b"\x00" not in name and b"/" not in name)

        if name.startswith(b"libskparagraph."):
            require(MEMBER.fullmatch(name) and payload >= 12 and name not in result)
            mach = stream.read(12)
            require(mach[:4] == b"\xcf\xfa\xed\xfe" and struct.unpack_from("<II", mach, 4) == (ARM64, 0))
            stream.seek(-12, io.SEEK_CUR)
            result[name] = dict(fingerprint(stream, payload), index=index)
        elif source:
            require(name in (b"__.SYMDEF", b"__.SYMDEF SORTED"))
        stream.seek(end)
        index += 1
    require(stream.tell() == size and result)
    return result


def inspect(klib, output, archive_sha256, archive_bytes):
    with open(klib, "rb") as source:
        require(0 < os.fstat(source.fileno()).st_size <= MAX_FILE)
        with zipfile.ZipFile(source) as bundle:
            entries = bundle.infolist()
            selected = [entry for entry in entries if entry.filename == ENTRY]
            require(len(entries) <= 8192 and len(selected) == 1)
            entry = selected[0]
            require(0 < entry.file_size <= MAX_NESTED and entry.orig_filename == ENTRY
                    and not entry.flag_bits & 1 and stat.S_IFMT(entry.external_attr >> 16) in (0, stat.S_IFREG)
                    and entry.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED))
            with bundle.open(entry) as stream:
                body = stream.read(MAX_NESTED + 1)
    identity = {"bytes": len(body), "sha256": hashlib.sha256(body).hexdigest()}
    require(len(body) == entry.file_size and identity == {"bytes": archive_bytes, "sha256": archive_sha256})
    thin = arm64_slice(body)
    expected = members(io.BytesIO(thin), len(thin), source=True)
    with open(output, "rb") as built:
        size = os.fstat(built.fileno()).st_size
        require(0 < size <= MAX_FILE)
        observed = members(built, size)
    require(expected.keys() == observed.keys() and all(
        (entry["bytes"], entry["sha256"]) == (observed[name]["bytes"], observed[name]["sha256"])
        for name, entry in expected.items()))
    return {"embedded_archive": identity, "members": [
        dict(row, name=name.decode("ascii")) for name, row in sorted(observed.items())
    ]}


if __name__ == "__main__":
    signal.alarm(12)
    try:
        print(json.dumps(inspect(sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]))))
    except (OSError, EOFError, ValueError, RuntimeError, zipfile.BadZipFile, NotImplementedError, struct.error):
        sys.exit(1)
