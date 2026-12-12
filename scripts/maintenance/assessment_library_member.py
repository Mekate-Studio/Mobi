#!/usr/bin/env python3
"""Inspect a bounded published AAR member in memory; never extract or execute it."""
import hashlib
import io
import json
import signal
import stat
import sys
import zipfile

MAX_BYTES = 8 * 1024 * 1024
MAX_ENTRIES = 4096
MEMBER_NAMES = ('classes.jar', 'libs/repackaged.jar')


def inspect(body, member_name='classes.jar'):
    if member_name not in MEMBER_NAMES:
        raise ValueError('unsupported_library_classifier_or_member')
    if not body or len(body) > MAX_BYTES:
        raise ValueError('library_aar_body_limit')
    with zipfile.ZipFile(io.BytesIO(body)) as archive:
        entries = archive.infolist()
        if len(entries) > MAX_ENTRIES:
            raise ValueError('library_aar_entry_limit')
        names = set()
        for entry in entries:
            name = entry.filename
            mode = entry.external_attr >> 16
            if (name != entry.orig_filename or name in names or name.startswith('/') or '\\' in name or '\x00' in name
                    or any(part in ('', '.', '..') for part in name.rstrip('/').split('/'))
                    or entry.flag_bits & 1
                    or stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR)):
                raise ValueError('library_aar_unsafe_or_duplicate_entry')
            names.add(name)
        if member_name not in names:
            raise ValueError('library_aar_member_missing')
        member = archive.getinfo(member_name)
        if (member.is_dir() or stat.S_IFMT(member.external_attr >> 16) not in (0, stat.S_IFREG)
                or member.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                or not 0 < member.file_size <= MAX_BYTES):
            raise ValueError('library_aar_member_limit')
        digest = hashlib.sha256()
        size = 0
        with archive.open(member) as stream:
            while chunk := stream.read(1024 * 1024):
                size += len(chunk)
                if size > MAX_BYTES:
                    raise ValueError('library_aar_member_limit')
                digest.update(chunk)
        if size != member.file_size:
            raise ValueError('library_aar_member_size_mismatch')
        return {'sha256': digest.hexdigest(), 'bytes': size}


if __name__ == '__main__':
    signal.alarm(10)
    try:
        result = {'state': 'collected', 'identity': inspect(sys.stdin.buffer.read(MAX_BYTES + 1), sys.argv[1])}
    except (ValueError, OSError, RuntimeError, zipfile.BadZipFile, NotImplementedError) as error:
        result = {'state': 'incomplete', 'reason': str(error) if isinstance(error, ValueError)
                  else 'library_aar_unreadable'}
    print(json.dumps(result))
