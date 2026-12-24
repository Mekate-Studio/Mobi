import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest
import zipfile
from unittest.mock import patch

import assessment_provenance as scanner
from assessment_embedded_classes import selected, shade_recipe
from assessment_provenance import collect


class ProvenanceTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='mobi-provenance-contract-')
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.cache = self.root / 'cache'
        self.home = self.root / 'home'
        self.cache.mkdir()
        self.home.mkdir()
        self.roots = {'cache': str(self.cache), 'home': str(self.home)}

    def archive(self, entries, scope='cache', name='a.jar'):
        path = pathlib.Path(self.roots[scope]) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(path, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
            for member, body in entries.items():
                archive.writestr(member, body)
        result = {'cache': {}, 'home': {}}
        result[scope][name] = {'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                               'bytes': path.stat().st_size}
        return result

    def fixtures(self):
        files = {'cache': {}, 'home': {}}
        for scope, name in [('cache', 'a.jar'), ('cache', 'b.jar'), ('home', 'z.jar')]:
            data = self.archive({}, scope, name)
            files[scope].update(data[scope])
        return files

    def priority(self, files, *paths):
        return {'schema': 1, 'state': 'collected', 'scope': 'inspection_priority_not_ownership',
                'source_bindings': {'compiler_classpaths_sha256': 'a' * 64, 'selected_plugins_sha256': 'b' * 64},
                'references': [{'path': '{' + scope + '}/' + name, 'identity': files[scope][name]}
                               for scope, name in paths], 'gaps': []}

    def test_matched_input_precedes_incidental_archives_without_raising_the_cap(self):
        files = self.fixtures()
        priority = self.priority(files, ('home', 'z.jar'))
        with patch.object(scanner, 'MAX_ARCHIVES', 2):
            report = collect(self.roots, files, priority)
            reversed_files = {scope: dict(reversed(list(values.items())))
                              for scope, values in reversed(list(files.items()))}
            repeated = collect(self.roots, reversed_files, priority)
        observed = [(row['scope'], row['path']) for row in report['archives']]
        self.assertEqual(observed, [('home', 'z.jar'), ('cache', 'a.jar')])
        self.assertEqual(observed, [(row['scope'], row['path']) for row in repeated['archives']])
        coverage = report['archive_inspection']
        self.assertEqual((coverage['matched_priority_jars'], coverage['inspected_priority_jars'],
                          coverage['deferred_jars']), (1, 1, 1))
        self.assertIn('archive_count_limit', report['gaps'])
        self.assertEqual(coverage['state'], 'incomplete')
        _, plan, _ = scanner.inspection_order(files, priority)
        self.assertNotIn('inspected_jars', plan)
        self.assertNotIn('inspected_priority_jars', plan)
        self.assertFalse(report['selected_classpath_proven'])
        self.assertEqual(report['identity_authority'], 'embedded_claims_not_independent_byte_attribution')

    def test_byte_budget_stops_after_prioritized_inputs(self):
        files = self.fixtures()
        priority = self.priority(files, ('home', 'z.jar'))
        with patch.object(scanner, 'MAX_ARCHIVE_BYTES', files['home']['z.jar']['bytes']):
            report = collect(self.roots, files, priority)
        self.assertEqual([(row['scope'], row['path']) for row in report['archives']], [('home', 'z.jar')])
        self.assertEqual(report['gaps'], ['archive_inspection_byte_limit'])
        self.assertEqual(report['archive_inspection']['deferred_jars'], 2)

    def test_equal_archives_share_metadata_only_after_each_path_is_verified(self):
        files = self.fixtures()
        with patch.object(scanner, 'jar_metadata', wraps=scanner.jar_metadata) as inspect:
            report = collect(self.roots, files)
        self.assertEqual(len(report['archives']), 3)
        self.assertEqual(inspect.call_count, 1)
        (self.home / 'z.jar').write_bytes(b'x' * files['home']['z.jar']['bytes'])
        with self.assertRaisesRegex(ValueError, 'downloaded artifact changed'):
            collect(self.roots, files)

    def test_excess_priority_and_unmatched_references_remain_explicit(self):
        files = self.fixtures()
        priority = self.priority(files, ('cache', 'a.jar'), ('cache', 'b.jar'), ('home', 'z.jar'))
        priority['references'].append({'path': '{home}/missing.jar', 'identity': files['home']['z.jar']})
        with patch.object(scanner, 'MAX_ARCHIVES', 2):
            report = collect(self.roots, files, priority)
        coverage = report['archive_inspection']
        self.assertEqual((coverage['unmatched_priority_jars'], coverage['deferred_priority_jars']), (1, 1))
        self.assertEqual(coverage['state'], 'incomplete')
        self.assertIn('archive_priority_reference_unmatched', report['gaps'])
        self.assertIn('archive_priority_count_limit', report['gaps'])

    def test_priority_conflicts_and_malformed_or_unsafe_hints_refuse(self):
        files = self.fixtures()
        good = self.priority(files, ('home', 'z.jar'))
        bad_paths = ['{home}/../z.jar', '{home}//z.jar', '{sdk}/z.jar', '/z.jar',
                     '{home}/a\nz.jar', '{home}/' + 'a' * 4096 + '.jar', '{home}/other.aar']
        for path in bad_paths:
            value = json.loads(json.dumps(good)); value['references'][0]['path'] = path
            with self.subTest(path=path[:80]), self.assertRaises(ValueError):
                collect(self.roots, files, value)
        for field in ('sha256', 'bytes'):
            value = json.loads(json.dumps(good))
            value['references'][0]['identity'][field] = 'c' * 64 if field == 'sha256' else 1
            with self.assertRaises(ValueError):
                collect(self.roots, files, value)
        value = json.loads(json.dumps(good)); value['references'].append(value['references'][0].copy())
        self.assertEqual(collect(self.roots, files, value)['archive_inspection']['matched_priority_jars'], 1)
        value['references'][-1] = {'path': '{home}/z.jar', 'identity': {'sha256': 'c' * 64, 'bytes': 1}}
        with self.assertRaises(ValueError):
            collect(self.roots, files, value)
        for change in ({'schema': 2}, {'schema': True}, {'state': 'passed'}, {'source_bindings': {}},
                       {'references': good['references'] * 1537}):
            with self.subTest(change=list(change)), self.assertRaises(ValueError):
                collect(self.roots, files, dict(good, **change))

    def test_unavailable_capture_retains_bounded_incidental_inspection_with_an_explicit_gap(self):
        priority = {'schema': 1, 'state': 'incomplete', 'scope': 'inspection_priority_not_ownership',
                    'references': [], 'gaps': ['archive_priority_capture_unavailable']}
        with patch.object(scanner, 'MAX_ARCHIVES', 1):
            report = collect(self.roots, self.fixtures(), priority)
        self.assertEqual(report['archive_inspection']['state'], 'incomplete')
        self.assertEqual(report['archive_inspection']['inspected_priority_jars'], 0)
        self.assertIn('archive_priority_capture_unavailable', report['gaps'])
        self.assertEqual(len(report['archives']), 1)

    def test_prioritized_archive_still_rejects_changed_bytes_and_symlink_ancestors(self):
        files = self.archive({}, 'home', 'real/z.jar')
        priority = self.priority(files, ('home', 'real/z.jar'))
        (self.home / 'real/z.jar').write_bytes(b'changed')
        with self.assertRaises(ValueError):
            collect(self.roots, files, priority)
        files = self.archive({}, 'home', 'real/z.jar')
        (self.home / 'alias').symlink_to(self.home / 'real', target_is_directory=True)
        files['home']['alias/z.jar'] = files['home'].pop('real/z.jar')
        with self.assertRaises(ValueError):
            collect(self.roots, files, self.priority(files, ('home', 'alias/z.jar')))

    def test_cli_retains_manifest_digest_and_explicit_non_authoritative_scope(self):
        files = self.fixtures(); priority = self.priority(files, ('home', 'z.jar'))
        inventory = self.root / 'fingerprints.json'; inventory.write_text(json.dumps(files))
        manifest = self.root / 'priority.json'; manifest.write_text(json.dumps(priority))
        result = subprocess.run([sys.executable, scanner.__file__, str(self.cache), str(self.home),
                                 str(inventory), str(manifest)], capture_output=True, check=True, timeout=5)
        report = json.loads(result.stdout)
        self.assertEqual(report['archive_inspection']['manifest_sha256'], hashlib.sha256(manifest.read_bytes()).hexdigest())
        self.assertEqual(report['archive_inspection']['scope'], 'inspection_priority_not_ownership')
        self.assertFalse(report['adoption_authorized'])

    def test_cli_input_text_limit_refuses_before_parsing_an_oversized_manifest(self):
        files = self.fixtures()
        inventory = self.root / 'fingerprints.json'; inventory.write_text(json.dumps(files))
        manifest = self.root / 'priority.json'
        with manifest.open('wb') as stream:
            stream.truncate(scanner.MAX_TEXT + 1)
        result = subprocess.run([sys.executable, scanner.__file__, str(self.cache), str(self.home),
                                 str(inventory), str(manifest)], capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b'archive input text limit', result.stderr)
        self.assertEqual(result.stdout, b'')

    def test_priority_cannot_open_a_fifo_or_directory_as_an_archive(self):
        identity = {'sha256': 'a' * 64, 'bytes': 1}
        for name in ('pipe.jar', 'directory.jar'):
            if name == 'pipe.jar':
                os.mkfifo(self.home / name)
            else:
                (self.home / name).mkdir()
            files = {'cache': {}, 'home': {name: identity}}
            with self.assertRaises(ValueError):
                collect(self.roots, files, self.priority(files, ('home', name)))

    def test_named_claim_is_bound_to_actual_bytes_without_claiming_independent_attribution(self):
        fingerprints = self.archive({'META-INF/maven/example/api/pom.properties':
                                     'groupId=example\nartifactId=api\nversion=1.2.3\n'})
        report = collect(self.roots, fingerprints)
        row = report['archives'][0]
        self.assertEqual(row['metadata'][0]['component'], {'group': 'example', 'name': 'api', 'version': '1.2.3'})
        self.assertEqual(row['identity'], fingerprints['cache']['a.jar'])
        self.assertFalse(report['selected_classpath_proven'])
        self.assertFalse(report['adoption_authorized'])

    def test_missing_or_multiple_metadata_remains_unassigned_instead_of_guessing_from_filename(self):
        report = collect(self.roots, self.archive({'x.txt': 'not Maven metadata'}))
        self.assertIn('no_embedded_maven_identity', report['archives'][0]['gaps'])
        entries = {f'META-INF/maven/example/{name}/pom.properties':
                   f'groupId=example\nartifactId={name}\nversion=1.2.3\n' for name in ['one', 'two']}
        report = collect(self.roots, self.archive(entries))
        self.assertIn('multiple_embedded_owners', report['archives'][0]['gaps'])

    def test_oversized_metadata_is_not_decompressed_or_accepted(self):
        fingerprints = self.archive({'META-INF/maven/example/api/pom.properties': 'x' * 20_000})
        report = collect(self.roots, fingerprints)
        self.assertEqual(report['archives'][0]['metadata'], [])
        self.assertIn('embedded_metadata_size_or_encryption', report['archives'][0]['gaps'])

    def test_publisher_classifier_recipe_binds_only_direct_exact_embedded_dependencies(self):
        pom = '''<project>
          <groupId>example.wrapper</groupId><artifactId>wrapper</artifactId><version>1.0</version>
          <properties><selected.version>2.0</selected.version></properties>
          <dependencies><dependency><groupId>example.runtime</groupId><artifactId>runtime</artifactId>
          <version>${selected.version}</version></dependency></dependencies>
          <build><plugins><plugin><artifactId>maven-shade-plugin</artifactId>
          <executions><execution><phase>package</phase><goals><goal>shade</goal></goals>
          <configuration><shadedArtifactAttached>true</shadedArtifactAttached>
          <shadedClassifierName>nodeps</shadedClassifierName><relocations><relocation>
          <pattern>example.runtime</pattern><shadedPattern>example.wrapper.runtime</shadedPattern>
          </relocation></relocations></configuration></execution></executions></plugin></plugins></build>
          </project>'''
        entry = 'META-INF/maven/example.runtime/runtime/pom.properties'
        props = 'groupId=example.runtime\nartifactId=runtime\nversion=2.0\n'
        mapping = 'META-INF/maven/example.wrapper/wrapper/pom.xml'

        def inspect(xml, metadata, classifier='nodeps'):
            identity = self.archive({mapping: xml, entry: metadata})['cache']['a.jar']
            return selected(str((self.cache / 'a.jar').resolve()), identity['sha256'], identity['bytes'],
                            lambda stream: shade_recipe(stream, 'example.wrapper', 'wrapper', '1.0', classifier))

        proof = inspect(pom, props)
        self.assertEqual(proof['components'], [{'group': 'example.runtime', 'name': 'runtime', 'version': '2.0'}])
        self.assertEqual(proof['mappings'], [['example/runtime/', 'example/wrapper/runtime/']])
        self.assertEqual(inspect(pom, props.replace('2.0', '3.0'))['components'], [])
        with self.assertRaises(ValueError):
            inspect(pom, props, 'sources')
        with self.assertRaises(ValueError):
            inspect('<!DOCTYPE project>' + pom, props)

    def test_changed_fingerprint_and_escaped_archive_refuse(self):
        fingerprints = self.archive({})
        fingerprints['cache']['a.jar']['sha256'] = 'a' * 64
        with self.assertRaises(ValueError):
            collect(self.roots, fingerprints)
        outside = self.root / 'outside.jar'
        outside.write_bytes(b'outside')
        (self.cache / 'alias.jar').symlink_to(outside)
        with self.assertRaises(ValueError):
            collect(self.roots, {'cache': {'alias.jar': {'sha256': 'b' * 64, 'bytes': 7}}, 'home': {}})


if __name__ == '__main__':
    unittest.main()
