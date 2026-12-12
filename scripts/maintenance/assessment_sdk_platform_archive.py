#!/usr/bin/env python3
"""Fingerprint the selected Android SDK platform members without extracting the ZIP."""
import hashlib
import io
import json
import re
import signal
import stat
import struct
import sys
import zipfile

MAX_ENTRIES = 32768
MAX_DIRECTORY_BYTES = 8 * 1024 * 1024


def fingerprint(archive, member, limit):
    mode = stat.S_IFMT(member.external_attr >> 16)
    if (member.is_dir() or mode not in (0, stat.S_IFREG)
            or member.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
            or not 0 < member.file_size <= limit):
        raise ValueError('sdk_platform_archive_member_limit')
    digest = hashlib.sha256()
    size = 0
    with archive.open(member) as stream:
        while chunk := stream.read(1024 * 1024):
            size += len(chunk)
            if size > limit:
                raise ValueError('sdk_platform_archive_member_limit')
            digest.update(chunk)
    if size != member.file_size:
        raise ValueError('sdk_platform_archive_member_size_mismatch')
    return {'sha256': digest.hexdigest(), 'bytes': size}


def inspect(body, jar_limit, properties_limit):
    # The supported SDK ZIP has one disk and no archive comment or ZIP64
    # directory. Bound directory parsing before creating ZipInfo objects.
    if len(body) < 22 or body[-22:-18] != b'PK\x05\x06':
        raise ValueError('sdk_platform_archive_unsupported_directory')
    disk, directory_disk, disk_count, count, size, offset, comment = struct.unpack('<4H2LH', body[-18:])
    if disk or directory_disk or comment or disk_count != count or offset + size != len(body) - 22:
        raise ValueError('sdk_platform_archive_unsupported_directory')
    if not 0 < count <= MAX_ENTRIES or not 0 < size <= MAX_DIRECTORY_BYTES:
        raise ValueError('sdk_platform_archive_entry_limit')

    with zipfile.ZipFile(io.BytesIO(body)) as archive:
        entries = archive.infolist()
        if len(entries) != count:
            raise ValueError('sdk_platform_archive_entry_count_mismatch')
        names = set()
        for entry in entries:
            name = entry.filename.rstrip('/')
            mode = stat.S_IFMT(entry.external_attr >> 16)
            if (entry.filename != entry.orig_filename or name in names or '\\' in name or ':' in name
                    or any(part in ('', '.', '..') for part in name.split('/'))
                    or entry.flag_bits & 1 or mode not in (0, stat.S_IFREG, stat.S_IFDIR)):
                raise ValueError('sdk_platform_archive_unsafe_or_duplicate_entry')
            names.add(name)

        # The publisher can give the archive root a different name from the installed SDK directory.
        jars = sorted(name for name in names if re.fullmatch(r'android-[A-Za-z0-9.]+/android\.jar', name))
        if len(jars) != 1:
            raise ValueError('sdk_platform_archive_jar_missing_or_ambiguous')
        jar = jars[0]
        properties = jar.rsplit('/', 1)[0] + '/source.properties'
        try:
            return {
                'android.jar': fingerprint(archive, archive.getinfo(jar), jar_limit),
                'source.properties': fingerprint(archive, archive.getinfo(properties), properties_limit),
            }
        except KeyError:
            raise ValueError('sdk_platform_archive_member_missing') from None


if __name__ == '__main__':
    signal.alarm(20)
    try:
        archive_limit, jar_limit, properties_limit = map(int, sys.argv[1:])
        body = sys.stdin.buffer.read(archive_limit + 1)
        if not body or len(body) > archive_limit:
            raise ValueError('sdk_platform_archive_body_limit')
        result = {'state': 'collected', 'members': inspect(body, jar_limit, properties_limit)}
    except ValueError as error:
        result = {'state': 'incomplete', 'reason': str(error)}
    except (OSError, RuntimeError, zipfile.BadZipFile, NotImplementedError):
        result = {'state': 'incomplete', 'reason': 'sdk_platform_archive_unreadable'}
    print(json.dumps(result))
