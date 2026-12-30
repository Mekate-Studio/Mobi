#!/usr/bin/env python3
"""Read exact Toolchain build-info constants from a checksum-bound local archive."""
import gzip
import hashlib
import io
import json
import os
import signal
import stat
import struct
import sys
import tarfile
import zipfile

from assessment_toolchain_build_info import InspectionError, MAX_BYTES, member_bytes

ARCHIVE_BYTES = 512 * 1024 * 1024
EXPANDED_BYTES = 1024 * 1024 * 1024
PRIMARY = 'lib/amper-build-info-jvm.jar'
COMPANION = 'extra/jars/amper-build-info-jvm.jar'
CLASS = 'org/jetbrains/amper/buildinfo/AmperBuild'
FIELDS = ('mavenVersion', 'commitHash')


class BoundedStream:
    def __init__(self, stream):
        self.stream = stream
        self.remaining = EXPANDED_BYTES

    def read(self, size):
        if not 0 <= size <= self.remaining:
            raise InspectionError('toolchain_archive_expansion_limit')
        data = self.stream.read(size)
        self.remaining -= len(data)
        return data


def build_constants(raw):
    # Read ConstantValue attributes of the two named fields, without loading the class.
    stream = io.BytesIO(raw)
    if stream.read(4) != b'\xca\xfe\xba\xbe':
        raise InspectionError('toolchain_archive_build_info_class_invalid')

    def number():
        return struct.unpack('>H', stream.read(2))[0]

    def constant(index, kind):
        entry = pool[index]
        if not entry or entry[0] != kind:
            raise InspectionError('toolchain_archive_build_info_class_invalid')
        return entry[1]

    def attributes():
        for _ in range(number()):
            name = constant(number(), 1)
            length = struct.unpack('>I', stream.read(4))[0]
            body = stream.read(length)
            if len(body) != length:
                raise InspectionError('toolchain_archive_build_info_class_invalid')
            yield name, body

    stream.read(4)  # Minor and major versions.
    pool = [None]
    count = number()
    widths = {3: 4, 4: 4, 5: 8, 6: 8, 9: 4, 10: 4, 11: 4, 12: 4, 15: 3, 17: 4, 18: 4}
    while len(pool) < count:
        tag = stream.read(1)[0]
        if tag == 1:
            value = stream.read(number())
        elif tag in (7, 8, 16, 19, 20):
            value = number()
        else:
            value = stream.read(widths[tag])
        pool.append((tag, value))
        if tag in (5, 6):
            pool.append(None)

    number()  # Class access flags.
    if constant(constant(number(), 7), 1) != CLASS.encode():
        raise InspectionError('toolchain_archive_build_info_class_invalid')
    number()  # Superclass.
    stream.read(2 * number())  # Interfaces.
    values = {}
    names = {name.encode(): name for name in FIELDS}
    for _ in range(number()):
        flags, name_index, descriptor = number(), number(), number()
        name = names.get(constant(name_index, 1))
        metadata = list(attributes())
        if name is None:
            continue
        matches = [data for key, data in metadata if key == b'ConstantValue']
        if (name in values or flags & 0x18 != 0x18 or constant(descriptor, 1) != b'Ljava/lang/String;'
                or len(matches) != 1 or len(matches[0]) != 2):
            raise InspectionError('toolchain_archive_build_info_class_invalid')
        index = struct.unpack('>H', matches[0])[0]
        values[name] = constant(constant(index, 8), 1).decode('ascii')
    if set(values) != set(FIELDS):
        raise InspectionError('toolchain_archive_build_info_class_invalid')
    return values


def inspect_archive(path, expected):
    def identity(info):
        return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns

    if os.path.realpath(path) != path:
        raise InspectionError('toolchain_archive_unsafe_path')
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as raw:
        before = os.fstat(raw.fileno())
        if not stat.S_ISREG(before.st_mode) or not 0 < before.st_size <= ARCHIVE_BYTES:
            raise InspectionError('toolchain_archive_size_or_type')
        digest = hashlib.sha256()
        remaining = before.st_size
        while remaining:
            block = raw.read(min(remaining, 1024 * 1024))
            if not block:
                raise InspectionError('toolchain_archive_bytes_changed')
            digest.update(block)
            remaining -= len(block)
        if raw.read(1) or digest.hexdigest() != expected:
            raise InspectionError('toolchain_archive_digest_mismatch')

        raw.seek(0)
        with gzip.GzipFile(fileobj=raw) as gzip_file, tarfile.open(fileobj=BoundedStream(gzip_file), mode='r|') as archive:
            members = {}
            for index, info in enumerate(archive):
                if index >= 16_384:
                    raise InspectionError('toolchain_archive_member_limit')
                name = info.name.removeprefix('./')
                if name not in (PRIMARY, COMPANION):
                    continue
                if name in members or not info.isfile() or not 0 < info.size <= MAX_BYTES:
                    raise InspectionError('toolchain_archive_build_info_member_invalid')
                body = archive.extractfile(info).read(MAX_BYTES + 1)
                if len(body) != info.size:
                    raise InspectionError('toolchain_archive_build_info_member_invalid')
                members[name] = body
        if identity(os.fstat(raw.fileno())) != identity(before) or identity(os.lstat(path)) != identity(before):
            raise InspectionError('toolchain_archive_bytes_changed')

    if PRIMARY not in members:
        raise InspectionError('toolchain_archive_build_info_member_missing')
    if COMPANION in members and members[PRIMARY] != members[COMPANION]:
        raise InspectionError('toolchain_archive_build_info_copies_disagree')
    build = member_bytes(members[PRIMARY], CLASS + '.class')
    fields = build_constants(build)
    return {'state': 'inspected', 'bytes': before.st_size, 'sha256': expected,
            'version': fields['mavenVersion'], 'revision': fields['commitHash'],
            'build_info_jar_sha256': {name: hashlib.sha256(body).hexdigest() for name, body in sorted(members.items())},
            'build_info_class_sha256': hashlib.sha256(build).hexdigest()}


if __name__ == '__main__':
    signal.alarm(40)
    try:
        result = inspect_archive(sys.argv[1], sys.argv[2])
    except FileNotFoundError:
        result = {'state': 'incomplete', 'reason': 'toolchain_archive_missing'}
    except InspectionError as error:
        result = {'state': 'incomplete', 'reason': str(error)}
    except (OSError, EOFError, IndexError, KeyError, ValueError, struct.error, tarfile.TarError, zipfile.BadZipFile):
        result = {'state': 'incomplete', 'reason': 'toolchain_archive_unreadable'}
    print(json.dumps(result))
