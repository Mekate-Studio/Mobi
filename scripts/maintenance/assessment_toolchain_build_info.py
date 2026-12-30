#!/usr/bin/env python3
"""Read one generated Toolchain source file without extracting the archive."""
import hashlib
import io
import json
import re
import signal
import stat
import sys
import zipfile

MAX_BYTES = 64 * 1024
MAX_MEMBER = 16 * 1024
MEMBER = 'main/org/jetbrains/amper/buildinfo/AmperBuild.kt'


class InspectionError(ValueError):
    pass


def member_bytes(body, member_name):
    if not body or len(body) > MAX_BYTES:
        raise InspectionError('toolchain_build_info_archive_limit')
    with zipfile.ZipFile(io.BytesIO(body)) as archive:
        entries = archive.infolist()
        if len(entries) > 64:
            raise InspectionError('toolchain_build_info_archive_limit')
        names = set()
        for entry in entries:
            name = entry.filename
            if (name != entry.orig_filename or name in names or '\\' in name
                    or any(part in ('', '.', '..') for part in name.rstrip('/').split('/'))
                    or entry.flag_bits & 1
                    or stat.S_IFMT(entry.external_attr >> 16) not in (0, stat.S_IFDIR, stat.S_IFREG)):
                raise InspectionError('toolchain_build_info_unsafe_archive')
            names.add(name)
        if member_name not in names:
            raise InspectionError('toolchain_build_info_member_missing')
        member = archive.getinfo(member_name)
        if (member.is_dir() or stat.S_IFMT(member.external_attr >> 16) not in (0, stat.S_IFREG)
                or not 0 < member.file_size <= MAX_MEMBER
                or member.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)):
            raise InspectionError('toolchain_build_info_member_limit')
        with archive.open(member) as stream:
            raw = stream.read(MAX_MEMBER + 1)
        if not 0 < len(raw) == member.file_size <= MAX_MEMBER:
            raise InspectionError('toolchain_build_info_member_limit')
        return raw


def inspect(body, version):
    raw = member_bytes(body, MEMBER)
    text = raw.decode('utf-8')
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.DOTALL)
    text = re.sub(r'^[ \t]*//[^\n]*', '', text, flags=re.MULTILINE)
    package = r'package org\.jetbrains\.amper\.buildinfo[ \t]*\r?\n'
    imports = r'(?:\s*import [a-zA-Z0-9_.]+[ \t]*\r?\n)*'
    header = r'\s*(?:public )?object AmperBuild[ \t]*\{'
    annotation = r'(?:@file:Suppress\("REDUNDANT_VISIBILITY_MODIFIER"\)\s*)?'
    match = re.fullmatch(r'\s*' + annotation + package + imports + header + r'([^{}]*)\}\s*', text)
    if not match or '"""' in text or '/*' in text or '*/' in text:
        raise InspectionError('toolchain_build_info_source_format')
    properties = match[1]
    result = {}
    for name in ('mavenVersion', 'commitHash'):
        if len(re.findall(r'\b(?:val|var)\s+' + name + r'\b', properties)) != 1:
            raise InspectionError('toolchain_build_info_source_format')
        value = re.search(r'^[ \t]*(?:public )?const val ' + name
                          + r': String = "([a-zA-Z0-9.-]+)"[ \t]*\r?$', properties, re.MULTILINE)
        if not value:
            raise InspectionError('toolchain_build_info_source_format')
        result[name] = value[1]

    if result['mavenVersion'] != version:
        raise InspectionError('toolchain_build_info_version_mismatch')
    if not re.fullmatch(r'[0-9a-f]{40}', result['commitHash']):
        raise InspectionError('toolchain_build_info_revision_unproven')
    return {'state': 'collected', 'revision': result['commitHash'], 'member_sha256': hashlib.sha256(raw).hexdigest()}


if __name__ == '__main__':
    signal.alarm(10)
    try:
        answer = inspect(sys.stdin.buffer.read(MAX_BYTES + 1), sys.argv[1])
    except UnicodeError:
        answer = {'state': 'incomplete', 'reason': 'toolchain_build_info_source_format'}
    except InspectionError as error:
        answer = {'state': 'incomplete', 'reason': str(error)}
    except (OSError, RuntimeError, EOFError, ValueError, zipfile.BadZipFile, NotImplementedError):
        answer = {'state': 'incomplete', 'reason': 'toolchain_build_info_archive_unreadable'}
    print(json.dumps(answer))
