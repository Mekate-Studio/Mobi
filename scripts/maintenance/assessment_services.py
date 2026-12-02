#!/usr/bin/env python3
"""Observe root service descriptors/member bytes; never extract or execute JARs."""
import hashlib
import io
import json
import re
import signal
import stat
import sys
import zipfile

MAX_BODY = 8 * 1024 * 1024
MAX_ENTRIES = 8192
MAX_DESCRIPTOR = 256 * 1024
MAX_MEMBER = 2 * 1024 * 1024
MAX_READ = 8 * 1024 * 1024
MAX_OUTPUT = 2 * 1024 * 1024
MAX_SERVICES = 64
MAX_PROVIDERS = 2000
NAME = re.compile(r'[A-Za-z_$][A-Za-z0-9_$]*(?:\.[A-Za-z_$][A-Za-z0-9_$]*)*\Z')


def identity(body):
    return {'sha256': hashlib.sha256(body).hexdigest(), 'bytes': len(body)}


def inspect(body):
    if not body or len(body) > MAX_BODY:
        raise ValueError('service_archive_body_limit')
    with zipfile.ZipFile(io.BytesIO(body)) as archive:
        entries = archive.infolist()
        if len(entries) > MAX_ENTRIES:
            raise ValueError('service_archive_entry_limit')
        names = {}
        for entry in entries:
            name, mode = entry.filename, stat.S_IFMT(entry.external_attr >> 16)
            if (name != entry.orig_filename or name in names or len(name.encode('utf-8')) > 1024
                    or name.startswith('/') or '\\' in name or '\x00' in name
                    or any(p in ('', '.', '..') for p in name.rstrip('/').split('/'))
                    or entry.flag_bits & 1
                    or mode not in ((0, stat.S_IFDIR) if entry.is_dir() else (0, stat.S_IFREG))):
                raise ValueError('service_archive_unsafe_or_duplicate_entry')
            # Metadata resources and module-info entries remain uninterpreted.
            # Versioned provider classes require a resolution model we lack.
            versioned_class = (name.startswith('META-INF/versions/') and not entry.is_dir()
                               and name.endswith('.class')
                               and not re.fullmatch(r'META-INF/versions/[1-9][0-9]*/module-info\.class', name))
            if versioned_class or name.lower().endswith('.jar'):
                raise ValueError('unsupported_service_archive_resolution_layout')
            names[name] = entry
        consumed = 0

        def read(entry, limit):
            nonlocal consumed
            if (entry.is_dir() or entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                    or entry.file_size > limit or consumed + entry.file_size > MAX_READ):
                raise ValueError('service_archive_member_or_read_limit')
            with archive.open(entry) as stream:
                data = stream.read(limit + 1)
            consumed += len(data)
            if len(data) != entry.file_size or len(data) > limit or consumed > MAX_READ:
                raise ValueError('service_archive_member_or_read_limit')
            return data

        services, members, count = [], {}, 0
        for name, entry in sorted(names.items()):
            if not name.startswith('META-INF/services/') or entry.is_dir():
                continue
            service = name.removeprefix('META-INF/services/')
            if not NAME.fullmatch(service):
                raise ValueError('unsupported_service_identifier')
            if len(services) >= MAX_SERVICES:
                raise ValueError('service_archive_descriptor_limit')
            data = read(entry, MAX_DESCRIPTOR)
            text = data.decode('utf-8')
            if '\x00' in text or any(len(line.encode('utf-8')) > 4096 for line in text.split('\n')):
                raise ValueError('service_archive_text_limit')
            providers = []
            for line in re.split(r'\r\n|\n|\r', text):
                provider = line.split('#', 1)[0].strip(' \t')
                if not provider:
                    continue
                if not NAME.fullmatch(provider):
                    raise ValueError('unsupported_service_identifier')
                if provider not in providers:
                    providers.append(provider)
                    count += 1
                    if count > MAX_PROVIDERS:
                        raise ValueError('service_archive_provider_limit')
            provider_members = {}
            for provider in providers:
                path = provider.replace('.', '/') + '.class'
                if path in names:
                    if path not in members:
                        members[path] = identity(read(names[path], MAX_MEMBER)) | {'path': path}
                    provider_members[provider] = members[path]
            services.append({'service': service, 'path': name, 'identity': identity(data),
                             'providers': providers, 'provider_members': provider_members})
        result = {'state': 'collected', 'artifact_identity': identity(body), 'services': services,
                  'module_descriptor_entries_present': any(n == 'module-info.class' or n.endswith('/module-info.class') for n in names),
                  'uninterpreted_versioned_resource_count': sum(n.startswith('META-INF/versions/') and not e.is_dir() and not n.endswith('.class') for n, e in names.items()),
                  'scope': 'root_descriptors_and_same_archive_class_members_not_class_validation_or_execution'}
        if len(json.dumps(result).encode()) > MAX_OUTPUT:
            raise ValueError('service_archive_output_limit')
        return result


if __name__ == '__main__':
    signal.setitimer(signal.ITIMER_REAL, min(10, float(sys.argv[1]) if len(sys.argv) > 1 else 10))
    try:
        result = inspect(sys.stdin.buffer.read(MAX_BODY + 1))
    except (ValueError, OSError, RuntimeError, zipfile.BadZipFile, NotImplementedError, EOFError) as error:
        result = {'state': 'incomplete', 'services': [],
                  'reason': str(error) if isinstance(error, ValueError) and not isinstance(error, UnicodeError)
                  else 'service_archive_unreadable'}
    print(json.dumps(result))
