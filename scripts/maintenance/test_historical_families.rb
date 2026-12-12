# frozen_string_literal: true

require_relative 'test_release_assessment'

module HistoricalFamiliesTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end

  def self.catalog(rows, records: ReleaseAssessmentTest.name_proofs)
    seed = ReleaseAssessmentTest.kotlin_catalog(records)
    identity = ->(value) { value.size == 1 ? value * 40 : value }
    raw = 'a' * 40 + "\trefs/tags/v2.5.0-RC\n" + rows.map do |name, object, peeled|
      identity.call(object) + "\trefs/tags/#{name}\n" + (peeled ? identity.call(peeled) + "\trefs/tags/#{name}^{}\n" : '')
    end.join
    calls = 0; http = Object.new
    http.define_singleton_method(:tag_refs) { |_repo| calls += 1; raw }
    value = Maintenance::AssessmentCatalog.channels(http, 'JetBrains/kotlin', '2.5.0-RC', seed)
    assert(calls == 1)
    inventory = value.fetch('tag_inventory')
    assert(inventory['historical_versions'] + inventory['newer_versions'] + inventory['unrecognized_tags'] + inventory['blocked_build_group']['count'] == inventory['tag_count'])
    [value, raw]
  end

  def self.seeds
    [['v1.4.0', 'b'], ['v1.4.1', 'c'], ['build-1.4-M1-eap-1', 'b'], ['build-1.4-M2-release-2', 'c']]
  end

  def self.family(value); value.fetch('tag_inventory').fetch('historical_namespace_families'); end

  test('published exact short names supply namespace witnesses with publication identity only') do
    short = ReleaseAssessmentTest.kotlin_record('v1.4-M1', 'Kotlin 1.4-M1', 3)
    value, = catalog([['v1.4-M1', 'b'], ['build-1.4-M1-eap-1', 'b']], records: ReleaseAssessmentTest.name_proofs + [short])
    evidence = value.dig('tag_inventory', 'historical_source_aliases')
    assert(evidence['classified_tags'] == 1 && !evidence['canonical_identity_established'])
    witness = evidence['witness_groups'][0]['examples'][0]
    assert(witness['witness_kind'] == 'published_short_namespace' && witness['publication_sha256'] == Maintenance.digest(short) && !witness.key?('version_lead'))
    assert(value['releases'].empty? && family(value)['classified_tags'].zero?)
  end

  test('short publication contradictions and insufficient generic evidence supply no witnesses') do
    mismatch = ReleaseAssessmentTest.kotlin_record('v1.4-M1', 'Kotlin 1.4-M2', 3)
    value, = catalog([['v1.4-M1', 'b'], ['build-1.4-M1-eap-1', 'b']], records: ReleaseAssessmentTest.name_proofs + [mismatch])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero? && value['gaps'].include?('unreadable_release_record'))
    short = ReleaseAssessmentTest.kotlin_record('v1.4-M1', 'Kotlin 1.4-M1', 3)
    value, = catalog([['v1.4-M1', 'b'], ['build-1.4-M1-eap-1', 'b']], records: [short])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags').zero? && family(value)['classified_tags'].zero?)
  end

  test('two independent targets classify an unpaired family member within its exact older namespace') do
    value, raw = catalog(seeds + [['build-1.4-M3-eap-3', 'd']]); evidence = family(value)
    assert(evidence['model_count'] == 1 && evidence['classified_tags'] == 1 && evidence['inventory_sha256'] == Digest::SHA256.hexdigest(raw))
    model = evidence['models'][0]
    assert(model['grammar'] == 'short-build' && model['namespace'] == [1, 4] && model['independent_target_count'] == 2)
    assert(evidence['examples'][0]['model_sha256'] == Maintenance.digest(model) && !evidence['canonical_identity_established'])
    assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 2 && value.dig('tag_inventory', 'historical_namespace_family_tags') == 1 && value['releases'].empty?)
  end

  test('IDE family calibration remains a namespace inference and does not invent version labels') do
    rows = [['v1.0.0', 'b'], ['v1.0.1', 'c'],
      ['beta2_/1.0.0-beta-1-IJ143-1-relay', 'b'], ['beta3_/1.0.0-beta-2-IJ143-2-relay', 'c'], ['beta4_/1.0.0-beta-3-IJ143-3-relay', 'd']]
    value, = catalog(rows); evidence = family(value)
    assert(evidence['classified_tags'] == 1 && evidence['models'][0]['grammar'] == 'beta-qualified-ide')
    assert(evidence['examples'][0]['namespace'] == [1, 0] && !evidence['examples'][0].key?('version_lead'))
  end

  test('aliases and distinct annotations of one target cannot establish independent proofs') do
    [[['v1.4.0', 'b'], ['build-1.4-M1-eap-1', 'b'], ['build-1.4-M2-release-2', 'b']],
     [['v1.4.0', 'f'], ['build-1.4-M1-eap-1', 'b', 'f'], ['build-1.4-M2-release-2', 'c', 'f']]].each do |rows|
      value, = catalog(rows + [['build-1.4-M3-eap-3', 'd']])
      assert(family(value)['model_count'].zero? && family(value)['classified_tags'].zero?)
    end
  end

  test('models never transfer to another namespace grammar current newer or unsupported name') do
    names = %w[build-1.3-M3-eap-3 build-2.5-M3-eap-3 build-2.6-M3-eap-3 beta2_/1.4.0-beta-3-IJ143-3-relay arbitrary-codename]
    value, = catalog(seeds + names.map { |name| [name, 'd'] })
    assert(family(value)['classified_tags'].zero? && value.dig('tag_inventory', 'unrecognized_tags') == names.size)
  end

  test('known target namespace conflicts veto a calibrated family') do
    [%w[v1.5.0], %w[v2.6.0], %w[v1.4.2 v1.5.0]].each do |versions|
      value, = catalog(seeds + versions.map { |name| [name, 'd'] } + [['build-1.4-M3-eap-3', 'd']])
      assert(family(value)['classified_tags'].zero? && value.dig('tag_inventory', 'diagnostic_gaps').include?('unrecognized_tag_catalog_entry'))
    end
  end

  test('unresolved publications veto family members despite clean-looking alternate witnesses') do
    bad = ReleaseAssessmentTest.kotlin_record('v1.4-RC1', 'Kotlin 1.4-RC', 3)
    value, = catalog(seeds + [['v1.4-RC1', 'd'], ['v1.4.2', 'd'], ['build-1.4-M3-eap-3', 'd']], records: ReleaseAssessmentTest.name_proofs + [bad])
    assert(family(value)['classified_tags'].zero? && value['gaps'].include?('unreadable_release_record'))
    # The same veto also removes an apparent calibration proof, rather than
    # letting family inference bypass the direct-target rule's refusal.
    value, = catalog(seeds + [['v1.4-RC1', 'b'], ['build-1.4-M3-eap-3', 'd']], records: ReleaseAssessmentTest.name_proofs + [bad])
    assert(family(value)['model_count'].zero? && family(value)['classified_tags'].zero?)
  end

  test('binding changes refuse and changed inventories do not carry earlier calibration') do
    value, raw = catalog(seeds + [['build-1.4-M3-eap-3', 'd']]); model = value['name_interpretation']; rows = Maintenance::AssessmentCatalog.tag_records(raw)
    [['example/owner', '2.5.0-RC'], ['JetBrains/kotlin', '2.6.0']].each do |repo, baseline|
      ReleaseAssessmentTest.reject('binding_changed') { Maintenance::AssessmentHistoricalFamilies.collect(rows, model, repo, baseline, Digest::SHA256.hexdigest(raw)) }
    end
    changed, = catalog([seeds[0], seeds[2], ['build-1.4-M3-eap-3', 'd']])
    assert(family(changed)['model_count'].zero? && family(changed)['classified_tags'].zero? && family(changed)['inventory_sha256'] != family(value)['inventory_sha256'])
  end

  test('bounded examples demonstrate independent targets and full proofs remain hashed') do
    extra = 8.times.map { |i| ["build-1.4-M1-eap-#{i + 10}", 'b'] }
    value, = catalog(seeds + extra + [['build-1.4-M3-eap-3', 'd']]); model = family(value)['models'][0]
    assert(model['direct_proof_count'] == 10 && model['proofs'].size <= 4 && model['proofs'].map { |p| p['target_sha'] }.uniq.size >= 2)
    assert(model['proofs_sha256'].match?(/\A[0-9a-f]{64}\z/) && family(value)['models_sha256'] == Maintenance.digest(family(value)['models']))
  end

  test('model overflow refuses all family credit while retaining direct evidence and accounting') do
    rows = 17.times.flat_map do |i|
      b = Digest::SHA1.hexdigest("left#{i}"); c = Digest::SHA1.hexdigest("right#{i}")
      [["v0.#{i}.0", b], ["v0.#{i}.1", c], ["build-0.#{i}-M1-eap-1", b], ["build-0.#{i}-M2-eap-2", c], ["build-0.#{i}-M3-eap-3", Digest::SHA1.hexdigest("unpaired#{i}")]]
    end
    value, = catalog(rows); evidence = family(value)
    assert(evidence['state'] == 'incomplete' && evidence['eligible_model_count'] == 17 && evidence['model_count'].zero? && evidence['classified_tags'].zero?)
    assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 34 && value.dig('tag_inventory', 'diagnostic_gaps').include?('historical_namespace_family_model_limit'))
  end

  test('dense families retain compact output and each tag is accounted exactly once') do
    rows = seeds + 2000.times.map { |i| ["build-1.4-M3-eap-#{i}", 'd'] }
    value, = catalog(rows); evidence = family(value)
    assert(evidence['classified_tags'] == 2000 && evidence['examples'].size <= 4 && evidence['model_count'] == 1)
    assert(value.dig('tag_inventory', 'historical_source_alias_tags') == 2 && value.dig('tag_inventory', 'historical_namespace_family_tags') == 2000)
    assert(JSON.generate(value).bytesize < 32 * 1024 && evidence['classified_tags_sha256'].match?(/\A[0-9a-f]{64}\z/))
  end

  def self.run
    failed = @tests.filter_map do |name, block|
      block.call; puts 'PASS ' + name; nil
    rescue StandardError => error
      warn 'FAIL ' + name + ': ' + error.message; name
    end
    puts "#{@tests.size} historical-family contracts, #{failed.size} failures"
    exit(failed.empty? ? 0 : 1)
  end
end
HistoricalFamiliesTest.run if $PROGRAM_NAME == __FILE__
