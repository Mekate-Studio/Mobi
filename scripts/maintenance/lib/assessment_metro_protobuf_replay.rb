# frozen_string_literal: true

require_relative 'assessment_metro_ios_jvm_origin'

module Maintenance
  # The captured dependency graph production and consumption path on iOS.
  class AssessmentMetroProtobufReplay < AssessmentMetroIosJvmOrigin
    MODULES = %w[shared-core shared-feature-home shared-feature-nearby-vehicle-map shared-di].freeze
    DEPS = { 'shared-core' => [], 'shared-feature-home' => ['shared-core'],
      'shared-feature-nearby-vehicle-map' => ['shared-core'], 'shared-di' => MODULES.take(3) }.freeze
    PKG = 'dev.zacsweers.metro.compiler.proto.'
    WIRE = 'dev.zacsweers.metro.compiler.shaded.com.squareup.wire.'
    SCHEMA = 'compiler/src/main/proto/dev/zacsweers/metro/compiler/proto/metro_metadata.proto'
    METADATA = 'dev.zacsweers.metro.compiler.ir.MetadataKt'
    TRACED = %w[MetroMetadata InjectedClassProto DependencyGraphProto ProviderFactoryProto].freeze

    def phase_plan(phase)
      MODULES.to_h do |name|
        @compilation_module = name
        plan = super(phase)
        selected = plan.fetch('arguments').filter_map do |arg|
          path = arg.delete_prefix('-library=')
          local_module(path) if path != arg && local_library?(path)
        end
        unless selected == DEPS.fetch(name)
          raise Failure, "Metro protobuf replay local KLib graph changed for #{name}"
        end

        [name, plan.merge('module' => name, 'local_modules' => selected)]
      end
    ensure
      @compilation_module = nil
    end

    def compilation_module
      @compilation_module || MODULE
    end

    def allowed_urls
      @phases.values.flat_map { |plans| plans.values.flat_map { |plan| plan.fetch('maven').keys } }.uniq.map { |path| maven_url(path) }
    end

    def observation_prefix
      "ios-protobuf-#{compilation_module}"
    end

    def local_library?(path)
      !local_module(path).nil?
    end

    def local_module(path)
      match = %r{\A\{work\}/build/tasks/_([a-z-]+)_compileIosSimulatorArm64Debug/\1\.klib\z}.match(path)
      match[1] if match
    end

    def resolved_library(captured, plan)
      dependency = local_module(captured)
      return super unless dependency

      plan.fetch('local_inputs').fetch(dependency).fetch('path')
    end

    def verify_inputs!(plan)
      super
      plan.fetch('local_inputs').each_value { |entry| verify_file!(entry.fetch('path'), entry.fetch('identity')) }
    end

    def phase(phase, service, provider:, verify_only: false)
      prepare_distribution(verify_only)
      results = {}
      outputs = {}
      MODULES.each do |name|
        @compilation_module = name
        plan = @phases.fetch(phase).fetch(name)
        local_inputs = plan.fetch('local_modules').to_h { |dependency| [dependency, outputs.fetch(dependency)] }
        results[name] = replay_invocation(phase, plan.merge('local_inputs' => local_inputs), service, provider: provider, verify_only: verify_only)
        path = File.join(@output, "#{observation_prefix}-#{phase}", 'compiled.klib')
        outputs[name] = { 'path' => path, 'identity' => { 'sha256' => Maintenance.file_sha(path), 'bytes' => File.size(path) } }
      end
      writer = results.fetch('shared-core').dig('protobuf_calls', 'encode')
      reader = results.fetch('shared-di').dig('protobuf_calls', 'decode')
      unless writer.any? { |event| event['message'] == 'InjectedClassProto' } &&
             reader.any? { |event| event['message'] == 'InjectedClassProto' }
        raise Failure, "Metro protobuf replay lacks Mobi producer and consumer calls for #{phase}"
      end

      schema = bind_schema(phase)
      results.fetch(MODULE).except('protobuf_calls').merge('protobuf_replay' => schema.merge(
        'state' => 'verified', 'target' => TARGET, 'invocations' => results, 'compiled_klibs' => outputs.transform_values { |entry| entry.fetch('identity') }))
    ensure
      @compilation_module = nil
    end

    def recording_profile(name)
      targets = TRACED.product(%w[encode decode]).map { |message, operation| "#{PKG}#{message}$Companion$ADAPTER$1::#{operation}" }
      TRACE.profile([name]).sub("#{name}::create<", "#{([name + '::create'] + targets).join(';')}<")
    end

    def additional_witness(directory, decoded, pid, path)
      groups = { 'encode' => [], 'decode' => [] }
      decoded.fetch('events').each do |event|
        name, operation, descriptor = event.values_at('owner', 'name', 'descriptor')
        message = TRACED.find { |type| name == "#{PKG}#{type}$Companion$ADAPTER$1" }
        next unless message && groups.key?(operation) && protobuf_signature?(message, operation, descriptor)

        raise Failure, 'Metro protobuf recording stack is truncated' unless event['truncated'] == false
        frames = event.fetch('frames')
        metadata_method = operation == 'encode' ? 'setMetroMetadata' : 'getMetroMetadata'
        next unless frames.include?('owner' => METADATA, 'name' => metadata_method)

        class_load(File.join(directory, 'classes.log'), name, pid, path)
        groups.fetch(operation) << { 'message' => message, 'adapter' => name, 'method' => operation,
          'descriptor' => descriptor, 'metadata_caller' => METADATA + '.' + metadata_method, 'stack_sha256' => Maintenance.digest(frames) }
      end
      { 'protobuf_calls' => groups.transform_values { |rows| rows.uniq.sort_by { |row| JSON.generate(row) } } }
    end

    def protobuf_signature?(message, operation, descriptor)
      wire = WIRE.tr('.', '/')
      value = "L#{PKG.tr('.', '/')}#{message};"
      if operation == 'decode'
        descriptor == "(L#{wire}ProtoReader;)#{value}"
      else
        %w[ProtoWriter ReverseProtoWriter].any? { |writer| descriptor == "(L#{wire}#{writer};#{value})V" }
      end
    end

    def source_schema(phase)
      reference = @row.dig('stages', 'upstream', 'interval_reference')
      path = File.join(@directory, reference.fetch('file'))
      AssessmentPacket.reference!(path, reference.fetch('sha256'))
      interval = JSON.parse(RANGE.read_range_file(path, AssessmentClasspaths::MAX_TEXT))
      records = interval.fetch('files').select { |entry| entry['filename'] == SCHEMA }
      unless records.one? && interval['source_method'] == 'git_endpoint_diff' &&
             interval.fetch(phase + '_commit') == @row.dig('stages', 'upstream', phase + '_commit')
        raise Failure, 'Metro protobuf source endpoint is missing or ambiguous'
      end
      file = records.first
      text = AssessmentSourceFormats.content(file, phase)
      { 'source_commit' => interval.fetch(phase + '_commit'), 'source_blob' => file.fetch(phase + '_blob'),
        'source_sha256' => file.fetch(phase + '_content_sha256'), 'schema' => AssessmentProto.new(text).parse }
    end

    def bind_schema(phase)
      source = source_schema(phase)
      schema = source.fetch('schema')
      plan = @phases.fetch(phase).fetch(MODULE)
      plugin = plan.fetch('plugin')
      identity = plan.dig('maven', plugin)
      jar = input_path(plugin, identity)
      verify_file!(jar, identity)
      native = File.join(@distribution, NATIVE_JAR)
      verify_file!(native, plan.fetch('native_jar'))
      helper = File.expand_path('../AssessmentMetroWireClasses.java', __dir__)
      rows = Dir.mktmpdir('mobi-metro-wire-') do |dir|
        log = File.join(dir, 'classes.tsv')
        status = Maintenance.run([plan.fetch('java'), '-Xmx128m', '-cp', [jar,native].join(File::PATH_SEPARATOR), helper, jar],
          cwd: dir, env: NO_ENV, log: log, stderr_log: File.join(dir, 'stderr.log'), timeout: 15)
        raise Failure, 'Metro protobuf generated classes could not be inspected' unless status.success?

        RANGE.read_range_file(log, 128 * 1024).lines(chomp: true).map { |line| line.split("\t", -1) }
      end
      owners = compare_schema(schema, rows)
      source.except('schema').merge('schema_sha256' => Maintenance.digest(schema), 'compiler_jar' => plugin,
        'compiler_jar_identity' => identity, 'generated_classes' => owners)
    end

    def compare_schema(schema, rows)
      names = schema.select { |row| %w[message enum].include?(row['kind']) }
      invariant = schema.select { |row| %w[syntax package option].include?(row['kind']) }
      unless invariant.any? { |row| row == { 'kind' => 'syntax', 'value' => 'proto3' } } &&
             invariant.any? { |row| row == { 'kind' => 'package', 'name' => PKG.delete_suffix('.') } }
        raise Failure, 'Metro protobuf schema dialect or package changed'
      end
      unless invariant.select { |row| row['kind'] == 'option' }.to_h { |row| [row['name'], row.dig('value', 'value')] } ==
               { 'java_package' => PKG.delete_suffix('.'), 'java_multiple_files' => 'true' }
        raise Failure, 'Metro protobuf code-generation options changed'
      end
      classes = rows.select { |row| row[0] == 'class' }
      unless classes.map { |row| row[1] }.sort == names.map { |row| row.fetch('owner') }.sort &&
             rows.all? { |row| %w[class field enum_value].include?(row[0]) }
        raise Failure, 'Metro protobuf generated class inventory differs from the schema'
      end

      names.to_h do |definition|
        owner, kind = definition.values_at('owner','kind')
        _, _, observed, class_sha, adapter_sha = classes.find { |row| row[1] == owner }
        unless observed == kind && [class_sha, adapter_sha].all? { |sha| AssessmentPacket::SHA.match?(sha.to_s) }
          raise Failure, "Metro protobuf generated class identity changed for #{owner}"
        end

        records = schema.select { |row| row['owner'] == owner }
        expected = records.filter_map do |row|
          case row['kind']
          when 'field' then expected_wire_field(row)
          when 'enum_value' then ['enum_value', owner, row.fetch('name'), row.fetch('number').to_s]
          end
        end
        members = rows.select { |row| row[1] == owner && row[0] != 'class' }
        normalized = members.map do |row|
          next row unless row[0] == 'field' && !row.last.empty?

          unless row.size == 9 && row[2] == row.last + '_'
            raise Failure, "Metro protobuf generated field alias differs for #{owner}"
          end
          row.dup.tap { |field| field[2] = field.last; field[-1] = '' }
        end
        unless expected.sort == normalized.sort
          raise Failure, "Metro protobuf generated fields or enum values differ for #{owner}"
        end
        [owner, { 'kind' => kind, 'class_sha256' => class_sha, 'adapter_sha256' => adapter_sha,
          'members' => records.select { |row| %w[field enum_value].include?(row['kind']) }.sort_by { |row| row.fetch('ordinal') },
          'generated_field_aliases' => members.select { |row| row[0] == 'field' && !row.last.empty? }.to_h { |row| [row.last, row[2]] } }]
      end
    end

    def expected_wire_field(row)
      type = row.fetch('type')
      scalar = %w[bool string int32 int64 float double].include?(type)
      adapter = scalar ? "#{WIRE}ProtoAdapter##{type.upcase}" : "#{PKG}#{type}#ADAPTER"
      label = case row.fetch('label')
              when 'implicit' then 'OMIT_IDENTITY'
              when 'optional', 'oneof' then 'OPTIONAL'
              when 'repeated' then scalar && type != 'string' ? 'PACKED' : 'REPEATED'
              else raise Failure, 'Unsupported Metro protobuf field label'
              end
      raise Failure, 'Unsupported Metro protobuf field options' unless row.fetch('options').empty?

      ['field', row.fetch('owner'), row.fetch('name'), row.fetch('number').to_s, adapter, label,
        row.fetch('oneof', ''), row.fetch('ordinal').to_s, '']
    end
  end
end
