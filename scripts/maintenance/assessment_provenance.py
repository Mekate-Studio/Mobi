#!/usr/bin/env python3
"""Bounded metadata inspection of owned downloaded bytes; never imports artifacts."""
import hashlib
import json
import os
import pathlib
import re
import sys
import zipfile

MAX_ARCHIVES = 3072
MAX_ARCHIVE_BYTES = 4 * 1024 * 1024 * 1024
MAX_METADATA = 16_384
MAX_HINTS = 1536  # Existing compiler-input (1024) plus plugin-input (512) bounds.
MAX_TEXT = 32 * 1024 * 1024
COORDINATE = re.compile(r"^[A-Za-z0-9_.+\-]+$")
SHA256 = re.compile(r'^[0-9a-f]{64}$')


def relative_name(name):
    if (not isinstance(name, str) or not name or len(name.encode('utf-8')) > 4096
            or any(ord(char) < 32 or ord(char) == 127 for char in name)
            or any(part in ('', '.', '..') for part in name.split('/'))):
        raise ValueError('unsafe archive inventory path')
    return name


def fingerprint(identity):
    if (not isinstance(identity, dict) or not isinstance(identity.get('sha256'), str)
            or not SHA256.fullmatch(identity['sha256']) or type(identity.get('bytes')) is not int
            or identity['bytes'] <= 0):
        raise ValueError('invalid archive fingerprint')
    return {key: identity[key] for key in ('sha256', 'bytes')}


def inspection_order(fingerprints, priority=None):
    if not isinstance(fingerprints, dict) or set(fingerprints) - {'cache', 'home'}:
        raise ValueError('unsupported archive inventory scope')
    jars = {}; uninspected = {}
    for scope, files in fingerprints.items():
        if not isinstance(files, dict):
            raise ValueError('invalid archive inventory')
        for name, identity in files.items():
            relative_name(name)
            if name.endswith('.jar'):
                jars[(scope, name)] = fingerprint(identity)
            else:
                kind = pathlib.Path(name).suffix or 'no_extension'
                uninspected[kind] = uninspected.get(kind, 0) + 1
    matched = set(); references = {}; gaps = []; state = 'not_requested'
    bindings = {}
    if priority is not None:
        if (not isinstance(priority, dict) or type(priority.get('schema')) is not int or priority['schema'] != 1
                or priority.get('scope') != 'inspection_priority_not_ownership'
                or priority.get('state') not in ('collected', 'incomplete')
                or not isinstance(priority.get('references'), list)
                or len(priority['references']) > MAX_HINTS):
            raise ValueError('invalid archive priority manifest')
        state = priority['state']
        if state == 'incomplete':
            if priority['references']:
                raise ValueError('incomplete archive priority contains references')
            gaps.append('archive_priority_capture_unavailable')
        else:
            bindings = priority.get('source_bindings')
            if (not isinstance(bindings, dict)
                    or set(bindings) != {'compiler_classpaths_sha256', 'selected_plugins_sha256'}
                    or not all(isinstance(value, str) and SHA256.fullmatch(value) for value in bindings.values())):
                raise ValueError('invalid archive priority source bindings')
            for reference in priority['references']:
                if not isinstance(reference, dict) or not isinstance(reference.get('path'), str):
                    raise ValueError('invalid archive priority reference')
                match = re.fullmatch(r'\{(cache|home)\}/(.+)', reference['path'])
                if not match or not reference['path'].endswith('.jar'):
                    raise ValueError('unsupported archive priority path')
                key = (match[1], relative_name(match[2])); identity = fingerprint(reference.get('identity'))
                if key in references and references[key] != identity:
                    raise ValueError('conflicting archive priority fingerprints')
                references[key] = identity
                if key in jars:
                    if jars[key] != identity:
                        raise ValueError('archive priority fingerprint disagrees with inventory')
                    matched.add(key)
            if len(matched) != len(references):
                gaps.append('archive_priority_reference_unmatched')
            if len(matched) > MAX_ARCHIVES:
                gaps.append('archive_priority_count_limit')
            state = 'incomplete' if gaps else 'complete'
    # Priority changes inspection coverage, never attribution. Exact path/byte
    # matches come first; all remaining downloaded JARs keep deterministic order.
    ordered = sorted(matched) + sorted(set(jars) - matched)
    if len(ordered) > MAX_ARCHIVES:
        gaps.append('archive_count_limit')
    scheduled = []
    scheduled_bytes = 0
    for key in ordered[:MAX_ARCHIVES]:
        size = jars[key]['bytes']
        if scheduled_bytes + size > MAX_ARCHIVE_BYTES:
            gaps.append('archive_inspection_byte_limit')
            break
        scheduled.append(key)
        scheduled_bytes += size
    if state != 'not_requested' and gaps:
        state = 'incomplete'
    receipt = {'scope': 'inspection_priority_not_ownership', 'state': state,
               'strategy': 'fingerprint_matched_inputs_first_v1', 'limit': MAX_ARCHIVES,
               'source_bindings': bindings, 'priority_references': len(references),
               'matched_priority_jars': len(matched), 'unmatched_priority_jars': len(references) - len(matched),
               'scheduled_priority_jars': min(len(matched), len(scheduled)),
               'deferred_priority_jars': max(0, len(matched) - len(scheduled)),
               'inventory_jars': len(ordered), 'scheduled_jars': len(scheduled),
               'scheduled_bytes': scheduled_bytes, 'byte_limit': MAX_ARCHIVE_BYTES,
               'deferred_jars': len(ordered) - len(scheduled), 'gaps': sorted(set(gaps))}
    return [(scope, name, jars[(scope, name)]) for scope, name in scheduled], receipt, uninspected


def archive_path(root, name):
    path = root
    for part in relative_name(name).split('/'):
        path = path / part
        if path.is_symlink():
            raise ValueError('archive path contains a symlink')
    if not path.resolve(strict=True).is_relative_to(root):
        raise ValueError('archive escaped owned cache')
    if not path.is_file():
        raise ValueError('archive is not a regular file')
    return path


def stream_state(stat):
    return stat.st_dev, stat.st_ino, stat.st_mode, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns


def jar_metadata(stream):
    metadata = []
    gaps = []
    try:
        with zipfile.ZipFile(stream) as archive:
            entries = [entry for entry in archive.infolist()
                       if entry.filename.startswith('META-INF/maven/')
                       and entry.filename.endswith('/pom.properties')]
            if len(entries) > 16:
                gaps.append('embedded_metadata_count_limit')
            else:
                for entry in entries:
                    if entry.file_size > MAX_METADATA or entry.flag_bits & 1:
                        gaps.append('embedded_metadata_size_or_encryption')
                        continue
                    raw = archive.read(entry)
                    props = {}
                    for line in raw.decode('utf-8', errors='strict').splitlines():
                        if '=' in line and not line.lstrip().startswith(('#', '!')):
                            key, value = line.split('=', 1)
                            props[key.strip()] = value.strip()
                    component = {key: props.get(prop, '') for key, prop in
                                 [('group', 'groupId'), ('name', 'artifactId'), ('version', 'version')]}
                    if not all(COORDINATE.fullmatch(value) for value in component.values()):
                        gaps.append('unreadable_embedded_coordinate')
                        continue
                    metadata.append({'member': entry.filename, 'component': component,
                                     'body': raw.decode('utf-8'), 'sha256': hashlib.sha256(raw).hexdigest()})
    except (zipfile.BadZipFile, UnicodeError, RuntimeError, OSError):
        gaps.append('archive_metadata_unreadable')
    if not metadata:
        gaps.append('no_embedded_maven_identity')
    if len(metadata) > 1:
        gaps.append('multiple_embedded_owners')
    return metadata, gaps


def collect(roots, fingerprints, priority=None):
    archives = []
    ordered, inspection, uninspected = inspection_order(fingerprints, priority)
    safe_roots = {}
    for scope in fingerprints:
        base = pathlib.Path(roots[scope])
        if base.is_symlink():
            raise ValueError('archive root is a symlink')
        safe_roots[scope] = base.resolve(strict=True)
    inspected = {}
    output_bytes = 0
    for scope, name, identity in ordered:
        root = safe_roots[scope]
        path = archive_path(root, name)
        key = identity['sha256'], identity['bytes']
        metadata = []
        gaps = []
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as stream:
            before = stream_state(os.fstat(stream.fileno()))
            if before[3] != identity['bytes']:
                raise ValueError('downloaded artifact changed before metadata inspection')
            digest = hashlib.sha256()
            size = 0
            for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                size += len(chunk)
                if size > identity['bytes']:
                    raise ValueError('downloaded artifact grew during metadata inspection')
                digest.update(chunk)
            if (digest.hexdigest(), size) != key:
                raise ValueError('downloaded artifact changed before metadata inspection')
            if key not in inspected:
                metadata, gaps = jar_metadata(stream)
                inspected[key] = metadata, gaps
            else:
                metadata, gaps = inspected[key]
            if stream_state(os.fstat(stream.fileno())) != before or stream_state(path.lstat()) != before:
                raise ValueError('downloaded artifact changed during metadata inspection')
        row = {'scope': scope, 'path': name, 'identity': identity, 'metadata': metadata, 'gaps': gaps}
        output_bytes += len(json.dumps(row))
        if output_bytes > MAX_TEXT:
            raise ValueError('archive metadata output limit')
        archives.append(row)
    # Planning a slot is not evidence that bytes were read. Add actual counts
    # only after the bounded scan returns; any fatal refusal emits no report.
    inspection['inspected_jars'] = len(archives)
    inspection['inspected_priority_jars'] = min(len(archives), inspection['scheduled_priority_jars'])
    return {'schema': 1, 'scope': 'owned_downloaded_jar_bytes', 'archives': archives,
            'gaps': inspection['gaps'], 'identity_authority': 'embedded_claims_not_independent_byte_attribution',
            'archive_inspection': inspection,
            'uninspected_downloaded_artifact_kinds': uninspected,
            'selected_classpath_proven': False, 'adoption_authorized': False}


if __name__ == '__main__':
    cache, home, fingerprint_path, *priority_paths = sys.argv[1:]
    if len(priority_paths) > 1:
        raise ValueError('expected at most one archive priority manifest')

    def read_json(path):
        with open(path, 'rb') as stream:
            body = stream.read(MAX_TEXT + 1)
        if len(body) > MAX_TEXT:
            raise ValueError('archive input text limit')
        return json.loads(body), hashlib.sha256(body).hexdigest()

    fingerprints, _ = read_json(fingerprint_path)
    priority, digest = read_json(priority_paths[0]) if priority_paths else (None, None)
    report = collect({'cache': cache, 'home': home}, fingerprints, priority)
    report['archive_inspection']['manifest_sha256'] = digest
    json.dump(report, sys.stdout)
