# frozen_string_literal: true

require_relative 'assessment_cli'
require 'tmpdir'

module SourceFormatsTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value, message = 'assertion failed'); raise message unless value; end

  def self.file(path, before, after, **extra)
    data = { 'filename' => path, 'status' => 'M', 'patch' => before.to_s.lines.map { |line| '-' + line }.join + after.to_s.lines.map { |line| '+' + line }.join }
    { 'baseline' => before, 'candidate' => after }.each do |phase, body|
      data[phase + '_content'] = body.to_s
      data[phase + '_content_sha256'] = Digest::SHA256.hexdigest(body.to_s)
      data[phase + '_blob'] = body.nil? ? '0' * 40 : Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
      data[phase + '_mode'] = body.nil? ? '000000' : '100644'
    end
    data.merge(extra.transform_keys(&:to_s))
  end

  def self.impact(changes, sources)
    Dir.mktmpdir('mobi-format-impact-') do |root|
      files = sources.to_h do |path, text|
        target = File.join(root, path); FileUtils.mkdir_p(File.dirname(target)); File.write(target, text)
        [path, { 'sha256' => Maintenance.file_sha(target) }]
      end
      File.write(File.join(root, 'maintenance-interop-workarounds.json'), JSON.generate('entries' => []))
      source = Struct.new(:files).new(files)
      Maintenance::AssessmentImpact.analyze(root, source, 'metro', { 'state' => 'collected', 'gaps' => [], 'files' => changes })
    end
  end

  def self.api(*members)
    "public final class example/Client {\n" + members.map { |member| "\t#{member}\n" }.join + "}\n"
  end

  SERVICE = 'runtime/src/main/resources/META-INF/services/example.Spi$Factory'

  test('service removal uses whole files so unchanged duplicate entries preserve membership') do
    change = file(SERVICE, "example.First\nexample.First # duplicate\nexample.Second\n", "example.First\nexample.Second\n")
    report = impact([change], 'shared-core/src/Client.kt' => 'import example.Spi.Factory')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['state'] == 'complete', 'service format was not decoded')
    assert(parsed['removed_providers'].empty? && parsed['added_providers'].empty? && !parsed['provider_order_changed'])
    assert(report['state'] == 'complete' && report['findings'].empty?)
  end

  test('service discovery changes keep ownership blocking and match qualified nested names') do
    change = file(SERVICE, "example.First\nexample.Second\n", "example.Second\nexample.First\nexample.New\n")
    report = impact([change], 'shared-core/src/Client.kt' => 'import example.Spi.Factory',
      'shared-core/src/Other.kt' => 'class Factory',
      'shared-core/src/Loader.java' => 'ServiceLoader.load(example.Spi$Factory.class)')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['added_providers'] == ['example.New'] && parsed['provider_order_changed'])
    assert(report['gaps'].include?('service_provider_owner_unproven') && report['state'] == 'incomplete')
    matches = report['changed_files'].first.fetch('qualified_source_matches')
    assert(matches.map { |match| match['path'] }.sort == %w[shared-core/src/Client.kt shared-core/src/Loader.java])
    assert(report['findings'].first['risk'] == 'service_provider_configuration_changed')
    assert(report['findings'].first['qualification'] == %w[android-test ios-test android-build-debug ios-build-debug])
    assert(!report['retirement_authorized'])
  end

  test('service parsing preserves comments CRLF empty endpoints and literal dollar identifiers') do
    change = file(SERVICE, nil, "\t example.Provider$Nested \t# UTF-8 comment é\r\n\r\nexample.Provider$Nested\r\n")
    parsed = Maintenance::AssessmentSourceFormats.analyze(change)
    assert(parsed['state'] == 'complete' && parsed['added_providers'] == ['example.Provider$Nested'])
    assert(parsed['baseline_providers'].empty? && parsed['candidate_providers'].size == 1)
    removed = Maintenance::AssessmentSourceFormats.analyze(file(SERVICE, "example.Provider\n", nil))
    assert(removed['removed_providers'] == ['example.Provider'])
  end

  test('missing changed binary oversized or symlink endpoint evidence cannot be understood') do
    normal = file(SERVICE, 'example.First', 'example.Second')
    variants = [normal.reject { |key, _| key == 'baseline_content' }, normal.merge('candidate_content_sha256' => 'a' * 64),
      normal.merge('baseline_mode' => '120000'), normal.merge('binary' => true),
      file(SERVICE, '', 'a' * (256 * 1024 + 1)), file(SERVICE, "example.Valid\n", "example.Name WithSpace\n"),
      file(SERVICE, '', "example.Ünicode\n"), file(SERVICE, '', "\fexample.Provider\n")]
    variants << file(SERVICE, '', "\xff".b)
    variants.each { |change| assert(Maintenance::AssessmentSourceFormats.analyze(change)['state'] == 'incomplete') }
  end

  test('API overload removal survives a remaining overload with the same name') do
    before = api('public final fun refresh (I)V', 'public final fun refresh (J)V')
    after = api('public final fun refresh (J)V')
    report = impact([file('api/client.api', before, after)], 'shared-core/src/Client.kt' => 'fun use(client: Client) { client.refresh(1) }')
    parsed = report['changed_files'].first['format_analysis']
    assert(parsed && parsed['state'] == 'complete')
    assert(parsed['removed_signatures'].size == 1 && parsed['removed_signatures'].first['descriptor'] == '(I)V')
    assert(parsed['removed_signatures'].first['owner'] == 'example/Client')
    assert(report['findings'].first['risk'] == 'possible_consumed_binary_api_removed_or_changed')
    assert(report['actual_source_matches'].first['symbols'].include?('refresh'))
  end

  test('API descriptors flags constructors and fields retain distinct complete signatures') do
    before = api('public fun <init> ()V', 'public final fun refresh ([ILjava/lang/String;)Ljava/lang/Object;', 'public static final field VALUE I')
    after = api('public fun <init> (I)V', 'public fun refresh ([JLjava/lang/String;)Ljava/lang/Object;', 'public static final field VALUE J')
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', before, after))
    assert(parsed['state'] == 'complete' && parsed['removed_signatures'].size == 3 && parsed['added_signatures'].size == 3)
    assert(parsed['removed_signatures'].all? { |entry| entry['owner'] == 'example/Client' })
    unchanged = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', api('public final fun refresh ()V'), api('final public fun refresh ()V')))
    assert(unchanged['removed_signatures'].empty? && unchanged['added_signatures'].empty?)
  end

  test('API class flags and supertype changes are preserved') do
    before = "public class example/Client : example/Parent, example/Interface {\n}\n"
    after = "public final class example/Client : example/Other {\n}\n"
    parsed = Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', before, after))
    assert(parsed['state'] == 'complete' && parsed['removed_signatures'].first['kind'] == 'class')
    assert(parsed['removed_signatures'].first['supertypes'] == %w[example/Parent example/Interface])
  end

  test('malformed unfamiliar and KLib dumps retain explicit incomplete states') do
    invalid = ["public fun refresh ()V\n", "public class example/Client {\n", api('public fun refresh (V)V'),
      api('public fun refresh ()Lmissing'), api('@UnknownAnnotation'), api('public final fun refresh ()V', 'public final fun refresh ()V')]
    invalid.each { |body| assert(Maintenance::AssessmentSourceFormats.analyze(file('api/client.api', '', body))['state'] == 'incomplete') }
    klib = Maintenance::AssessmentSourceFormats.analyze(file('api/client.klib.api', '', '// KLib ABI dump'))
    assert(klib['state'] == 'incomplete' && klib['gaps'].include?('unsupported_klib_api_dump'))
    entries = Array.new(2001) { |index| "example.Provider#{index}\n" }.join
    assert(Maintenance::AssessmentSourceFormats.analyze(file(SERVICE, '', entries))['gaps'].include?('source_format_entry_limit'))
  end

  test('supported formats cannot hide opaque binaries or unrelated unsupported changes') do
    report = impact([file('api/client.api', '', api('public fun refresh ()V')),
      { 'filename' => 'tests/wrapper.jar', 'binary' => true, 'patch' => '' },
      { 'filename' => 'metadata.proto', 'patch' => '+message Unknown {}' }], 'shared-core/src/Client.kt' => 'Client().refresh()')
    assert(report['state'] == 'incomplete' && report['gaps'].include?('opaque_runtime_binary_change'))
    assert(report['gaps'].include?('unsupported_source_change_format'))
  end

  test('small complete API comparisons still obtain exact format endpoint content') do
    change = file(SERVICE, 'example.First', 'example.Second')
    http = Object.new
    http.define_singleton_method(:remaining_seconds) { 77 }
    http.define_singleton_method(:get) do |url|
      if url.include?('/compare/')
        { 'status' => 'ahead', 'base_commit' => { 'sha' => 'a' * 40 }, 'merge_base_commit' => { 'sha' => 'a' * 40 },
          'files' => [{ 'filename' => SourceFormatsTest::SERVICE, 'patch' => '-example.First\n+example.Second' }] }
      else
        { 'sha' => url.end_with?('1.0.0') ? 'a' * 40 : 'b' * 40 }
      end
    end
    calls = []
    fallback = lambda do |repository, before, after, seconds:|
      calls << [repository, before, after, seconds]
      { 'state' => 'collected', 'files' => [change], 'gaps' => [] }
    end
    result = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', { 'tag' => '1.1.0' }, git_fallback: fallback)
    assert(result['state'] == 'collected' && result['files'].first['baseline_content'] == 'example.First')
    assert(calls == [['example/owner', 'a' * 40, 'b' * 40, 77]])
    missing = Maintenance::AssessmentCatalog.interval(http, 'example/owner', '1.0.0', { 'tag' => '1.1.0' })
    assert(missing['state'] == 'incomplete' && missing['gaps'].include?('source_format_endpoint_text_required'))
  end

  def self.repository(generations)
    Dir.mktmpdir('mobi-format-git-') do |repo|
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => repo, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      git = lambda do |*args, input: ''|
        output, error, status = Open3.capture3(env, '/usr/bin/git', '-c', 'maintenance.auto=false', '-c', 'gc.auto=0', '-C', repo, *args,
          stdin_data: input, unsetenv_others: true)
        raise error unless status.success?
        output.strip
      end
      git.call('init', '--quiet')
      stream = +''
      generations.each_with_index do |files, index|
        stream << "commit refs/heads/main\nmark :#{index + 1}\ncommitter Fixture <fixture@example.invalid> #{index + 1} +0000\ndata 7\nfixture\n"
        stream << "from :#{index}\n" unless index.zero?
        stream << "deleteall\n"
        files.each do |path, (mode, body)|
          stream << "M #{mode} inline #{JSON.generate(path)}\ndata #{body.bytesize}\n#{body}\n"
        end
        stream << "\n"
      end
      git.call('fast-import', '--quiet', input: stream + "done\n")
      before = git.call('rev-parse', 'refs/heads/main~1')
      after = git.call('rev-parse', 'refs/heads/main')
      yield repo, before, after
    end
  end

  test('real Git endpoint capture preserves full texts modes identities additions and deletions') do
    old = { SERVICE => ['100644', "example.First\nexample.First\nexample.Second\n"],
      'api/deleted.api' => ['100644', api('public fun refresh ()V')] }
    current = { SERVICE => ['100644', "example.First\nexample.Second\n"],
      'api/added.api' => ['100644', api('public fun refresh (I)V')] }
    repository([old, current]) do |repo, before, after|
      facts = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
      assert(facts.size == 3)
      facts.each { |fact| assert(Maintenance::AssessmentSourceFormats.analyze(fact)['state'] == 'complete') }
      assert(facts.find { |fact| fact['filename'] == SERVICE }['baseline_content'] == old.fetch(SERVICE).last)
      assert(facts.find { |fact| fact['filename'] == 'api/deleted.api' }['candidate_mode'] == '000000')
      assert(facts.find { |fact| fact['filename'] == 'api/added.api' }['baseline_content'] == '')
    end
  end

  test('capture refuses oversized blobs and symlink modes without following a target') do
    old = { 'api/large.api' => ['100644', ''], SERVICE => ['100644', 'example.First'] }
    current = { 'api/large.api' => ['100644', 'x' * (256 * 1024 + 1)], SERVICE => ['120000', '/unowned/target'] }
    repository([old, current]) do |repo, before, after|
      facts = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
      assert(facts.find { |fact| fact['filename'] == 'api/large.api' }['content_gaps'].include?('source_format_file_size_limit'))
      assert(facts.find { |fact| fact['filename'] == SERVICE }['content_gaps'].include?('source_format_regular_file_required'))
      facts.each { |fact| assert(Maintenance::AssessmentSourceFormats.analyze(fact)['state'] == 'incomplete') }
    end
  end

  test('endpoint text is charged to the existing aggregate source transport budget') do
    body = api(*25.times.map { |index| "public final fun call#{index} ()V" })
    repository([{ 'api/client.api' => ['100644', body] }, { 'api/client.api' => ['100644', body.sub('call24', 'refresh')] }]) do |repo, before, after|
      original_limit = Maintenance::AssessmentGit::MAX_PATCHES
      begin
        Maintenance::AssessmentGit.send(:remove_const, :MAX_PATCHES)
        Maintenance::AssessmentGit.const_set(:MAX_PATCHES, 1024)
        begin
          Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30)
          raise 'Expected aggregate endpoint text limit'
        rescue Maintenance::Failure => error
          assert(error.message == 'source_git_text_limit', error.message)
        end
      ensure
        Maintenance::AssessmentGit.send(:remove_const, :MAX_PATCHES)
        Maintenance::AssessmentGit.const_set(:MAX_PATCHES, original_limit)
      end
    end
  end

  def self.run
    failures = 0
    @tests.each do |name, test|
      test.call; puts 'PASS ' + name
    rescue StandardError => error
      failures += 1; warn "FAIL #{name}: #{error.class}: #{error.message}\n#{error.backtrace.first(3).join("\n")}"
    end
    puts "#{@tests.size} source-format contracts, #{failures} failures"
    exit(failures.zero? ? 0 : 1)
  end
end

SourceFormatsTest.run if $PROGRAM_NAME == __FILE__
