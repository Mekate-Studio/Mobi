#!/usr/bin/env python3
"""Bounded fingerprints of Java class entries in an exact, owned ZIP."""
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
from xml.etree import ElementTree

from assessment_provenance import stream_state

MAX_CONTAINER = 96 * 1024 * 1024
MAX_ENTRIES = 65_536
MAX_CLASS = 4 * 1024 * 1024
MAX_CLASSES_BYTES = 192 * 1024 * 1024
NAME = re.compile(r'^[A-Za-z0-9_$.+@/-]+\.class$')
COORDINATE = re.compile(r'[A-Za-z0-9_+.-]{1,120}')
PACKAGE = re.compile(r'[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+')
MAX_METADATA = 128 * 1024


def classes(stream):
    result = {}
    used = 0
    with zipfile.ZipFile(stream) as jar:
        entries = jar.infolist()
        if len(entries) > MAX_ENTRIES:
            raise ValueError('embedded archive entry limit')
        for entry in entries:
            name = entry.filename
            if not name.endswith('.class') or name.rpartition('/')[-1] == 'module-info.class':
                continue
            if (not NAME.fullmatch(name) or len(name) > 512 or name in result
                    or any(part in ('', '.', '..') for part in name.split('/'))
                    or entry.flag_bits & 1 or not 1 <= entry.file_size <= MAX_CLASS):
                raise ValueError('unsupported or duplicate embedded class')
            used += entry.file_size
            if used > MAX_CLASSES_BYTES:
                raise ValueError('embedded archive expanded byte limit')
            with jar.open(entry) as member:
                body = member.read(entry.file_size + 1)
            if len(body) != entry.file_size or body[:4] != b'\xca\xfe\xba\xbe':
                raise ValueError('embedded class bytes unavailable')
            result[name] = [hashlib.sha256(body).hexdigest(), len(body)]
    return result


def log4j_classes(stream):
    with zipfile.ZipFile(stream) as jar:
        entries = jar.infolist()
        if len(entries) > MAX_ENTRIES:
            raise ValueError('embedded archive entry limit')
        names = [entry.filename for entry in entries if re.fullmatch(
            r'(?:META-INF/versions/[0-9]+/)?org/apache/log4j/.+\.class', entry.filename
        )]
        if len(set(names)) != len(names) or len(names) > 1024 or any(
            len(name) > 512 or not NAME.fullmatch(name) or
            any(part in ('', '.', '..') for part in name.split('/')) for name in names
        ):
            raise ValueError('unsupported Log4j namespace entry')
        return sorted(names)


def archive_text(jar, name):
    matches = [entry for entry in jar.infolist() if entry.filename == name]
    if len(matches) != 1:
        raise ValueError('missing or duplicate Maven packaging metadata')
    entry = matches[0]
    if not 1 <= entry.file_size <= MAX_METADATA or entry.flag_bits & 1:
        raise ValueError('unsupported Maven packaging metadata')
    with jar.open(entry) as member:
        body = member.read(MAX_METADATA + 1)
    if len(body) != entry.file_size:
        raise ValueError('Maven packaging metadata changed')
    return body


def packaging_member(stream, name, size):
    with zipfile.ZipFile(stream) as jar:
        if len(jar.infolist()) > MAX_ENTRIES:
            raise ValueError('embedded archive entry limit')
        body = archive_text(jar, name)
        entry = jar.getinfo(name)
        stream.seek(entry.header_offset)
        header = struct.unpack('<4s5H3I2H', stream.read(30))
        if header[0] != bytes((80, 75, 3, 4)):
            raise ValueError('invalid ZIP local file header')
        length = 30 + sum(header[-2:]) + entry.compress_size
        return {'directory': {'offset': jar.start_dir, 'length': size - jar.start_dir},
                'entry': {'offset': entry.header_offset, 'length': length},
                'sha256': hashlib.sha256(body).hexdigest()}


def shade_recipe(stream, group, artifact, version, classifier):
    coordinate = (group, artifact, version)
    if not all(COORDINATE.fullmatch(part) and part not in ('.', '..') for part in coordinate):
        raise ValueError('unsupported packaging coordinate')
    with zipfile.ZipFile(stream) as jar:
        if len(jar.infolist()) > MAX_ENTRIES:
            raise ValueError('embedded archive entry limit')
        pom = archive_text(jar, f'META-INF/maven/{group}/{artifact}/pom.xml')
        if re.search(rb'<!\s*(?:DOCTYPE|ENTITY)', pom, re.I) or b'\0' in pom:
            raise ValueError('unsupported Maven packaging XML')
        project = ElementTree.fromstring(pom)
        for node in project.iter():
            node.tag = node.tag.rpartition('}')[2]
        if (project.findtext('groupId') or project.findtext('parent/groupId'),
                project.findtext('artifactId'),
                project.findtext('version') or project.findtext('parent/version')) != coordinate:
            raise ValueError('Maven packaging identity changed')

        properties = project.find('properties')
        values = {node.tag: (node.text or '').strip() for node in properties} if properties is not None else {}
        values.update({'project.groupId': group, 'project.version': version})

        def resolve(value):
            if value and re.fullmatch(r'\$\{[A-Za-z0-9_.-]+\}', value):
                return values.get(value[2:-1])
            return value

        candidates = []
        for plugin in project.findall('build/plugins/plugin'):
            if plugin.findtext('groupId') not in (None, 'org.apache.maven.plugins') or plugin.findtext('artifactId') != 'maven-shade-plugin':
                continue
            for execution in plugin.findall('executions/execution'):
                config = execution.find('configuration')
                if (config is not None and execution.findtext('phase') in ('package', None)
                        and [goal.text for goal in execution.findall('goals/goal')] == ['shade']
                        and (config.findtext('shadedClassifierName') or '') == classifier
                        and (config.findtext('shadedArtifactAttached') == 'true') == bool(classifier)):
                    candidates.append(config)
        if len(candidates) != 1:
            raise ValueError('missing unambiguous publisher shade execution')
        config = candidates[0]
        mappings = []
        for entry in config.findall('relocations/relocation'):
            source = resolve(entry.findtext('pattern'))
            target = resolve(entry.findtext('shadedPattern'))
            if (source is None or target is None or not PACKAGE.fullmatch(source.rstrip('.'))
                    or not PACKAGE.fullmatch(target.rstrip('.')) or entry.find('includes') is not None
                    or entry.find('excludes') is not None):
                raise ValueError('unsupported publisher shade mapping')
            mappings.append([source.rstrip('.').replace('.', '/') + '/', target.rstrip('.').replace('.', '/') + '/'])
        if not 1 <= len(mappings) <= 8 or len({row[0] for row in mappings}) != len(mappings) or len({row[1] for row in mappings}) != len(mappings):
            raise ValueError('ambiguous publisher shade mapping')

        components = []
        minimized_components = []
        minimized = config.findtext('minimizeJar') == 'true'
        includes = [entry.text for entry in config.findall('artifactSet/includes/include')]
        exclusive = minimized and bool(includes) and config.find('artifactSet/excludes') is None
        for node in project.findall('dependencies/dependency'):
            if (node.findtext('scope') not in (None, 'compile', 'runtime')
                    or node.findtext('optional') == 'true' or node.findtext('classifier')
                    or node.findtext('type') not in (None, 'jar')):
                continue
            dep = [resolve(node.findtext(key)) for key in ('groupId', 'artifactId', 'version')]
            if not all(value and COORDINATE.fullmatch(value) and value not in ('.', '..') for value in dep[:2]):
                continue
            try:
                props = archive_text(jar, f'META-INF/maven/{dep[0]}/{dep[1]}/pom.properties').decode('utf-8')
            except ValueError:
                continue
            pairs = [line.partition('=')[::2] for line in props.splitlines() if not line.startswith('#') and '=' in line]
            embedded = dict(pairs)
            version = embedded.get('version')
            if (len(pairs) != 3 or embedded.get('groupId') != dep[0] or embedded.get('artifactId') != dep[1]
                    or not version or not COORDINATE.fullmatch(version) or version in ('.', '..')):
                continue
            item = dict(zip(('group', 'name', 'version'), [*dep[:2], version]))
            if dep[2] == version:
                components.append(item)
            # If version management is inherited, the exact published wrapper
            # records its resolved version. The class subset must still match.
            if (exclusive and includes in ([dep[0]], [':'.join(dep[:2])])
                    and (dep[2] == version or node.find('version') is None)):
                minimized_components.append(item)
        return {'pom_sha256': hashlib.sha256(pom).hexdigest(), 'components': components, 'mappings': mappings,
                'minimized_components': minimized_components}



def selected(path, sha, size, inspect=classes):
    if not 1 <= size <= MAX_CONTAINER or os.path.realpath(path) != path:
        raise ValueError('invalid embedded archive path or size')
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as stream:
        before = os.fstat(stream.fileno())
        if not stat.S_ISREG(before.st_mode) or before.st_size != size:
            raise ValueError('embedded archive size changed')
        digest = hashlib.sha256()
        total = 0
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            total += len(block)
            if total > size:
                raise ValueError('embedded archive grew')
            digest.update(block)
        if total != size or digest.hexdigest() != sha:
            raise ValueError('embedded archive bytes changed')
        result = inspect(stream)
        if not stream_state(before) == stream_state(os.fstat(stream.fileno())) == stream_state(os.lstat(path)):
            raise ValueError('embedded archive changed during inspection')
        return result


if __name__ == '__main__':
    signal.alarm(40)
    try:
        if len(sys.argv) == 1:
            payload = sys.stdin.buffer.read(MAX_CONTAINER + 1)
            if len(payload) > MAX_CONTAINER:
                raise ValueError('embedded publisher byte limit')
            value = classes(io.BytesIO(payload))
        elif len(sys.argv) == 5 and sys.argv[1] == '--log4j-classes':
            path, sha, size = sys.argv[2:]
            value = selected(path, sha, int(size), log4j_classes)
        elif len(sys.argv) == 6 and sys.argv[1] == '--source-entry':
            path, sha, size, entry = sys.argv[2:]

            def inspect_source(stream):
                with zipfile.ZipFile(stream) as jar:
                    if len(jar.infolist()) > MAX_ENTRIES:
                        raise ValueError('embedded archive entry limit')
                    return archive_text(jar, entry).decode('utf-8')

            value = selected(path, sha, int(size), inspect_source)
        elif len(sys.argv) == 6 and sys.argv[1] == '--packaging-member':
            path, sha, size, entry = sys.argv[2:]
            value = selected(path, sha, int(size), lambda stream: packaging_member(stream, entry, int(size)))
        elif len(sys.argv) == 9 and sys.argv[1] == '--shade':
            path, sha, size, group, artifact, version, classifier = sys.argv[2:]
            value = selected(path, sha, int(size), lambda stream: shade_recipe(stream, group, artifact, version, classifier))
        else:
            path, sha, size = sys.argv[1:]
            value = selected(path, sha, int(size))
        report = json.dumps(value, separators=(',', ':'), sort_keys=True)
        if len(report) > 16 * 1024 * 1024:
            raise ValueError('embedded inventory output limit')
        print(report)
    except (OSError, ValueError, RuntimeError, ElementTree.ParseError, zipfile.BadZipFile, struct.error):
        sys.exit(2)
