# frozen_string_literal: true

require_relative 'lib/assessment_provider_trace'
require_relative 'lib/assessment_git'
require_relative 'lib/process_group'
require 'tmpdir'

module ProviderTraceTest
  @tests = []
  def self.test(name, &block); @tests << [name, block]; end
  def self.assert(value); raise 'assertion failed' unless value; end
  def self.rejects(reason)
    yield
    raise 'expected rejection'
  rescue Maintenance::Failure => error
    assert(error.message == reason)
  end

  Trace = Maintenance::AssessmentProviderTrace
  PROVIDER = 'dev.zacsweers.metro.compiler.compat.K2Factory'

  def self.event
    { 'type' => 'jdk.MethodTrace', 'owner' => PROVIDER, 'name' => 'create', 'descriptor' => Trace::DESCRIPTOR,
      'time' => '2026-12-02T22:00:00Z', 'loader_id' => 3, 'loader_name' => 'app', 'truncated' => false,
      'frames' => [ { 'owner' => Trace::SELECTOR, 'name' => 'create' }, { 'owner' => Trace::REGISTRAR, 'name' => 'registerExtensions' } ] }
  end

  test('filters preserve nested binary names and reject broad or foreign targets') do
    targets = [PROVIDER, PROVIDER + '$Nested']
    assert(Trace.profile(targets).include?(targets.map { |name| name + '::create' }.join(';')))
    [PROVIDER + '*', '::create', 'java.lang.Runtime', PROVIDER + ';java.lang.Runtime'].each do |name|
      rejects('provider_trace_target_invalid') { Trace.profile([name]) }
    end
    rejects('provider_trace_target_limit') { Trace.profile(Array.new(129, PROVIDER)) }
  end

  test('only factory method execution on the supported selection path receives credit') do
    assert(Trace.executions([event], [PROVIDER]).size == 1)
    %w[jdk.ClassLoad jdk.ExecutionSample].each { |type| assert(Trace.executions([event.merge('type' => type)], [PROVIDER]).empty?) }
    assert(Trace.executions([event.merge('frames' => [])], [PROVIDER]).empty?)
    assert(Trace.executions([event.merge('descriptor' => '()Ljava/lang/Object;')], [PROVIDER]).empty?)
    assert(Trace.executions([event.merge('owner' => PROVIDER + 'Other')], [PROVIDER]).empty?)
    rejects('provider_trace_stack_truncated') { Trace.executions([event.merge('truncated' => true)], [PROVIDER]) }
  end

  test('selection must precede registrar and an unrelated method cannot bridge the path') do
    assert(Trace.executions([event.merge('frames' => event['frames'].reverse)], [PROVIDER]).empty?)
    frames = [{ 'owner' => 'example.Unrelated', 'name' => 'create' }] + event['frames']
    assert(Trace.executions([event.merge('frames' => frames)], [PROVIDER]).empty?)
    bridge = [{ 'owner' => PROVIDER, 'name' => 'create' }] + event['frames']
    assert(Trace.executions([event.merge('frames' => bridge)], [PROVIDER]).size == 1)
  end

  test('related endpoint descriptors include unchanged factories and preserve immutable identities') do
    Dir.mktmpdir do |repo|
      env = { 'PATH' => '/usr/bin:/bin', 'HOME' => repo, 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }
      git = lambda do |*args, input: ''|
        out, err, status = Open3.capture3(env, '/usr/bin/git', '-C', repo, *args, stdin_data: input, unsetenv_others: true)
        raise err unless status.success?
        out.strip
      end
      git.call('init', '--quiet')
      path = 'compiler-compat/v1/src/main/resources/META-INF/services/' + Trace::SERVICE
      stable = path.sub('/v1/', '/v2/')
      stream = +''
      2.times do |i|
        stream << "commit refs/heads/main\nmark :#{i + 1}\ncommitter Fixture <fixture@example.invalid> #{i + 1} +0000\ndata 1\nx\n"
        stream << "from :1\n" unless i.zero?
        { path => PROVIDER + (i.zero? ? '' : '$New') + "\n", stable => PROVIDER + '$Stable' + "\n" }.each do |name, body|
          stream << "M 100644 inline #{JSON.generate(name)}\ndata #{body.bytesize}\n#{body}\n"
        end
        stream << "\n"
      end
      git.call('fast-import', '--quiet', input: stream + "done\n")
      before = git.call('rev-parse', 'main~1'); after = git.call('rev-parse', 'main')
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
      files = Maintenance::AssessmentGit.read_repository(repo, before, after, deadline: deadline)
      leads = Maintenance::AssessmentGit.provider_leads(repo, before, after, files, deadline: deadline)
      assert(leads['state'] == 'collected' && leads['targets'] == [PROVIDER, PROVIDER + '$New', PROVIDER + '$Stable'])
      assert(leads['phases']['baseline'].size == 2 && leads['phases']['candidate'].size == 2)
      assert(leads['phases']['baseline'].all? { |row| row['commit'] == before && row['blob'].match?(/\A[0-9a-f]{40}\z/) && row['content_sha256'].match?(/\A[0-9a-f]{64}\z/) })
      assert(Maintenance::AssessmentGit.provider_leads(repo, before, after, [], deadline: deadline)['state'] == 'not_requested')
    end
  end

  test('recording bounds reject symlinks oversized files and aggregate file counts') do
    Dir.mktmpdir do |control|
      control = File.realpath(control)
      path = File.join(control, 'hotspot-pid-23-id-1-2026_12_02.jfr')
      File.symlink('/dev/null', path)
      rejects('provider_trace_unsafe_recording') { Trace.files!(control) }
      File.unlink(path)
      File.open(path, 'w') { |file| file.truncate(Trace::MAX_FILE + 1) }
      rejects('provider_trace_file_limit') { Trace.files!(control) }
      File.unlink(path)
      65.times { |i| File.write(File.join(control, "hotspot-pid-#{i + 2}-id-1-2026_12_02.jfr"), '') }
      rejects('provider_trace_recording_limit') { Trace.files!(control) }
    end
  end

  test('artifact member name joins keep byte-origin and successful-return limits') do
    row = { 'component' => 'example:plugin:1', 'identity' => { 'sha256' => 'a' * 64, 'bytes' => 12 },
      'inventory' => { 'state' => 'collected', 'services' => [{ 'service' => Trace::SERVICE, 'providers' => [PROVIDER], 'provider_members' => { PROVIDER => {} } }] } }
    trace = { 'executions' => [event] }
    lead = Trace.artifact_leads(trace, { 'artifacts' => [row] }).fetch(PROVIDER)
    assert(lead['artifacts'].size == 1 && !lead['defining_artifact_proven'])
    row['inventory']['services'].first['provider_members'] = {}
    assert(Trace.artifact_leads(trace, { 'artifacts' => [row] })[PROVIDER]['artifacts'].empty?)
  end

  test('missing requested filter leads remain incomplete rather than not requested') do
    assert(Trace.start('/unused', '/unused', nil)['state'] == 'not_requested')
    result = Trace.start('/unused', '/unused', [])
    assert(result['state'] == 'incomplete' && result['gaps'] == ['provider_trace_filter_leads_unavailable'])
  end

  def self.lineage_fixture
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir); java = File.join(dir, 'jdk'); FileUtils.mkdir_p(File.join(java, 'bin'))
      File.write(File.join(java, 'bin/java'), 'reviewed fixture'); File.chmod(0o755, File.join(java, 'bin/java'))
      nonce = 'b' * 32; millis = (Time.now.to_i - 5) * 1000 + 100
      make = lambda do |pid, sha, start|
        { 'identity' => { 'file' => "hotspot-pid-#{pid}-id-1-2026_12_03.jfr", 'sha256' => sha * 64, 'uid' => Process.uid },
          'jvms' => [{ 'pid' => pid, 'start_millis' => start, 'tagged' => true }], 'starts' => [], 'executions' => [] }
      end
      parent = make.call(101, 'a', millis); child = make.call(102, 'c', millis + 200)
      child['executions'] = [event]
      parent['starts'] = [{ 'pid' => 102, 'time' => Time.at((millis + 100) / 1000.0).utc.iso8601(6), 'command' => File.join(java, 'bin/java') + ' @' + dir + '/child.args' }]
      owner = { 'pid' => 101, 'uid' => Process.uid, 'start' => Time.at(millis / 1000.0 - 20).strftime('%a %b %d %H:%M:%S %Y'),
        'last_observed_at' => Time.at(millis / 1000.0 + 1).utc.iso8601(6), 'ownership_proof' => { 'kind' => 'jvm_tag', 'nonce' => nonce } }
      yield [parent, child], [owner], java, nonce, dir
    end
  end

  test('short JVM needs a tagged startup identity and one recorded launch from an observed parent') do
    lineage_fixture do |docs, owners, java, nonce, workspace|
      bind = -> { Trace.process_bindings(docs, owners, java, nonce: nonce, workspace: workspace) }
      result = bind.call.fetch('c' * 64)
      assert(result['kind'] == 'parent_jfr_java_start' && result['parent_pid'] == 101 && result['signal_authority'] == false)
      docs[1]['jvms'][0]['tagged'] = false
      rejects('provider_trace_vm_identity_unproven') { bind.call }
      docs[1]['jvms'][0]['tagged'] = true
      docs[0]['starts'][0]['command'] = File.join(java, 'bin/java') + ' @/outside/child.args'
      rejects('provider_trace_process_ownership_unproven') { bind.call }
      docs[0]['starts'][0]['command'] = File.join(java, 'bin/java') + ' @' + workspace + '/child.args'
      owners[0]['last_observed_at'] = Time.at(docs[0]['jvms'][0]['start_millis'] / 1000.0 - 1).utc.iso8601(6)
      rejects('provider_trace_process_ownership_unproven') { bind.call }
      owners[0]['last_observed_at'] = Time.now.utc.iso8601(6)
      File.chmod(0o4755, File.join(java, 'bin/java'))
      rejects('provider_trace_process_ownership_unproven') { bind.call }
    end
  end

  test('missing parents PID substitutions conflicting UIDs and unrelated launch times get no credit') do
    lineage_fixture do |docs, owners, java, nonce, workspace|
      bind = -> { Trace.process_bindings(docs, owners, java, nonce: nonce, workspace: workspace) }
      owners[0]['uid'] = Process.uid + 1
      rejects('provider_trace_process_ownership_unproven') { bind.call }
      owners[0]['uid'] = Process.uid
      docs[0]['starts'][0]['time'] = Time.now.utc.iso8601(6)
      rejects('provider_trace_process_ownership_unproven') { bind.call }
      docs[1]['jvms'][0]['pid'] = 999
      rejects('provider_trace_vm_identity_unproven') { bind.call }
    end
  end

  # Quality keeps Java 21. The explicit native JDK runs this live contract.
  if ARGV.first == '--runtime'
    java = File.realpath(ARGV.fetch(1))
    test('live fast child binds through startup lineage without a child ps sample; loading alone receives no credit') do
      Dir.mktmpdir do |dir|
        dir = File.realpath(dir)
        File.write(File.join(dir, 'CompatContext.java'), <<~JAVA)
          package dev.zacsweers.metro.compiler.compat;
          public class CompatContext {
            public static class ChosenFactory { public CompatContext create() { return new CompatContext(); } }
            public static class UnusedFactory { public CompatContext create() { return new CompatContext(); } }
            public static class Companion { public static CompatContext create() { return new ChosenFactory().create(); } }
          }
        JAVA
        File.write(File.join(dir, 'MetroCompilerPluginRegistrar.java'), <<~JAVA)
          package dev.zacsweers.metro.compiler;
          import dev.zacsweers.metro.compiler.compat.CompatContext;
          public class MetroCompilerPluginRegistrar {
            public static Object registerExtensions() { return CompatContext.Companion.create(); }
            public static void main(String[] args) throws Exception {
              if (args.length > 0) {
                registerExtensions();
                java.nio.file.Files.writeString(java.nio.file.Path.of(args[0] + ".ready"), "ready");
                new ProcessBuilder(System.getProperty("java.home") + "/bin/java", "@" + args[0]).inheritIO().start().waitFor();
                Thread.sleep(1000); return;
              }
              Class.forName(CompatContext.UnusedFactory.class.getName()); registerExtensions();
            }
          }
        JAVA
        status = Maintenance.run([File.join(java, 'bin/javac'), '-d', dir, File.join(dir, 'CompatContext.java'), File.join(dir, 'MetroCompilerPluginRegistrar.java')],
          cwd: dir, env: Trace.clean_env(java), log: File.join(dir, 'compile.log'), timeout: 15)
        assert(status.success?)
        targets = %w[ChosenFactory UnusedFactory].map { |name| 'dev.zacsweers.metro.compiler.compat.CompatContext$' + name }
        capture = Trace.start(dir, java, targets); assert(capture['state'] == 'enabled')
        options = capture.delete('java_tool_options'); nonce = 'b' * 32
        args = File.join(dir, 'child.args'); File.write(args, ['-cp', dir, Trace::REGISTRAR].join("\n") + "\n")
        env = Trace.clean_env(java).merge('JAVA_TOOL_OPTIONS' => options + ' -Dmobi.maintenance.owner=' + nonce)
        pid = Process.spawn(env, File.join(java, 'bin/java'), '-Dmobi.maintenance.owner=' + nonce, '-cp', dir, Trace::REGISTRAR, args, unsetenv_others: true, out: File.join(dir, 'run.log'), err: [:child, :out])
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
        until File.file?(args + '.ready')
          raise 'parent JVM did not reach readiness' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
          sleep 0.01
        end
        owner = Maintenance::ProcessGroup.identity(pid).merge('last_observed_at' => Time.now.utc.iso8601(6), 'ownership_proof' => { 'kind' => 'jvm_tag', 'nonce' => nonce })
        assert(Process.wait2(pid).last.success?)
        observed = Trace.decode(dir, java, capture, [owner], nonce: nonce, workspace: dir)
        assert(observed['state'] == 'observed' && observed['executions'].map { |row| row['owner'] }.uniq == [targets.first])
        assert(observed['executions'].map { |row| row['process_binding'] }.uniq.sort == %w[live_os_observation parent_jfr_java_start])
        assert(!observed['successful_return_proven'] && !observed['defining_artifact_proven'] && !observed['complete_classloader_proven'])
        assert(Trace.decode(dir, java, capture, [], nonce: nonce, workspace: dir)['gaps'] == ['provider_trace_process_ownership_unproven'])
        assert(Trace.decode(dir, java, capture, [owner], nonce: 'c' * 32, workspace: dir)['state'] == 'incomplete')
        File.binwrite(Trace.files!(dir).first, 'corrupt')
        corrupt = Trace.decode(dir, java, capture, [owner], nonce: nonce, workspace: dir)
        assert(corrupt['state'] == 'incomplete' && corrupt['executions'].empty?)
      end
    end
  end

  @tests.each do |name, block|
    block.call
    puts "PASS #{name}"
  rescue StandardError => error
    warn "FAIL #{name}: #{error.full_message}"
    exit 1
  end
  puts "#{@tests.size} provider trace contracts passed"
end
