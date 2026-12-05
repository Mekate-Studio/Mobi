# frozen_string_literal: true

require_relative 'core'
require_relative 'assessment_proto'
require_relative 'assessment_codeowners'

module Maintenance
  # Structural observations only. Full endpoint text prevents patch-context and
  # duplicate-entry mistakes; it does not prove classloader ownership or ABI safety.
  module AssessmentSourceFormats
    MAX_BYTES = 256 * 1024
    MAX_ENTRIES = 2000
    JAVA_PART = '[A-Za-z_$][A-Za-z0-9_$]*'
    JVM_PART = '[A-Za-z_$][A-Za-z0-9_$-]*'
    JVM_NAME = "#{JVM_PART}(?:/#{JVM_PART})*"
    JVM_TYPE = "\\[{0,255}(?:[BCDFIJSZ]|L#{JVM_NAME};)"
    CLASS_FLAGS = %w[public protected private static final abstract interface annotation enum synthetic deprecated].freeze
    MEMBER_FLAGS = %w[public protected private static final abstract synthetic bridge varargs native synchronized strictfp transient volatile deprecated].freeze
    SERVICE = %r{(?:\A|/)META-INF/services/([^/]+)\z}
    module_function

    def format(path)
      return 'space_codeowners' if path == '.space/CODEOWNERS'
      return 'java_service_provider' if path.match?(SERVICE)
      return 'protobuf_schema' if path.end_with?('.proto')
      return 'unsupported_klib_api' if path.end_with?('.klib.api')
      return 'jvm_api_dump' if path.end_with?('.api')
      nil
    end

    def needs_content?(path)
      %w[java_service_provider jvm_api_dump protobuf_schema space_codeowners].include?(format(path))
    end

    def content(file, phase)
      body = file.fetch(phase + '_content')
      raise Failure, 'source_format_endpoint_missing' unless body.is_a?(String)
      raise Failure, 'source_format_file_size_limit' if body.bytesize > MAX_BYTES
      mode = file.fetch(phase + '_mode')
      raise Failure, 'source_format_regular_file_required' unless %w[000000 100644 100755].include?(mode)
      raise Failure, 'source_format_absent_endpoint_not_empty' if mode == '000000' && !body.empty?
      sha = Digest::SHA256.hexdigest(body)
      blob = mode == '000000' ? '0' * 40 : Digest::SHA1.hexdigest("blob #{body.bytesize}\0" + body)
      raise Failure, 'source_format_content_digest_mismatch' unless file[phase + '_content_sha256'] == sha && file[phase + '_blob'] == blob
      text = body.dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'source_format_utf8_required' unless text.valid_encoding? && !text.include?("\0")
      raise Failure, 'source_format_line_limit' if text.lines.any? { |line| line.bytesize > 4096 }
      text
    end

    def providers(text)
      values = text.split(/\r\n|\n|\r/).filter_map do |line|
        value = line.split('#', 2).first.to_s.gsub(/\A[ \t]+|[ \t]+\z/, '')
        next if value.empty?
        raise Failure, 'unsupported_service_identifier' unless value.match?(/\A#{JAVA_PART}(?:\.#{JAVA_PART})*\z/)
        value
      end.uniq
      raise Failure, 'source_format_entry_limit' if values.size > MAX_ENTRIES
      values
    end

    def flags(text, allowed)
      values = text.split
      raise Failure, 'unsupported_jvm_api_flags' if values.empty? || values.uniq.size != values.size || !(values - allowed).empty?
      values.sort
    end

    def api_entries(text)
      entries = []; owner = nil; seen = {}
      text.each_line do |raw|
        line = raw.strip
        next if line.empty?
        if line == '}'
          raise Failure, 'unbalanced_jvm_api_dump' unless owner
          owner = nil; next
        end
        if (match = line.match(/\A(.+?)\bclass\s+(#{JVM_NAME})(?:\s*:\s*(#{JVM_NAME}(?:\s*,\s*#{JVM_NAME})*))?\s*\{\z/))
          raise Failure, 'unbalanced_jvm_api_dump' if owner
          owner = match[2]
          entry = { 'kind' => 'class', 'owner' => owner, 'flags' => flags(match[1], CLASS_FLAGS),
            'supertypes' => match[3].to_s.split(/\s*,\s*/).reject(&:empty?) }
          key = ['class', owner]
        elsif (match = line.match(/\A(.+?)\b(fun|field)\s+(\S+)\s+(\S+)\z/))
          raise Failure, 'jvm_api_member_owner_missing' unless owner
          kind, name, descriptor = match.captures.drop(1)
          raise Failure, 'unsupported_jvm_api_member_name' unless name.match?(/\A#{JVM_PART}\z/) || kind == 'fun' && %w[<init> <clinit>].include?(name)
          grammar = kind == 'fun' ? /\A\((?:#{JVM_TYPE})*\)(?:#{JVM_TYPE}|V)\z/ : /\A#{JVM_TYPE}\z/
          raise Failure, 'unsupported_jvm_api_descriptor' unless descriptor.match?(grammar)
          raise Failure, 'unsupported_jvm_api_constructor' if %w[<init> <clinit>].include?(name) && !descriptor.end_with?(')V')
          entry = { 'kind' => kind == 'fun' ? 'method' : 'field', 'owner' => owner, 'name' => name,
            'descriptor' => descriptor, 'flags' => flags(match[1], MEMBER_FLAGS) }
          key = [entry['kind'], owner, name, descriptor]
        else
          raise Failure, 'unsupported_jvm_api_dump_syntax'
        end
        raise Failure, 'duplicate_jvm_api_entry' if seen[key]
        seen[key] = true
        entries << entry
        raise Failure, 'source_format_entry_limit' if entries.size > MAX_ENTRIES
      end
      raise Failure, 'unbalanced_jvm_api_dump' if owner
      entries.sort_by { |entry| JSON.generate(entry) }
    end

    def entry_symbols(entry)
      owner = entry.fetch('owner').split(/[\/$]/).last
      name = entry['name']
      [owner, name && !name.start_with?('<') ? name.split('-').first : nil].compact.uniq
    end

    def analyze(file)
      result = { 'state' => 'incomplete', 'format' => format(file.fetch('filename')), 'gaps' => [],
        'symbols' => [], 'qualified_names' => [], 'structural_change' => false }
      raise Failure, 'unsupported_klib_api_dump' if result['format'] == 'unsupported_klib_api'
      raise Failure, 'source_format_binary_input' if file['binary']
      result['gaps'].concat(Array(file['content_gaps']))
      return result unless result['gaps'].empty?
      before, after = %w[baseline candidate].map { |phase| content(file, phase) }
      if result['format'] == 'space_codeowners'
        result.merge!(AssessmentSpaceCodeowners.analyze(before, after, max_entries: MAX_ENTRIES))
      elsif result['format'] == 'protobuf_schema'
        old, current = [before, after].map.with_index do |text, index|
          phase = index.zero? ? 'baseline' : 'candidate'
          file[phase + '_mode'] == '000000' ? [] : AssessmentProto.new(text).parse
        end
        removed, added = old - current, current - old
        # Schema names are not generated Java/Kotlin identities or graph owners.
        result.merge!('removed_records' => removed, 'added_records' => added,
          'schema_names' => (old + current).select { |entry| %w[message enum].include?(entry['kind']) }.map { |entry| entry['owner'] }.uniq.sort,
          'structural_change' => !removed.empty? || !added.empty?)
      elsif result['format'] == 'java_service_provider'
        service = file['filename'].match(SERVICE)[1]
        raise Failure, 'unsupported_service_identifier' unless service.match?(/\A#{JAVA_PART}(?:\.#{JAVA_PART})*\z/)
        old, current = providers(before), providers(after)
        common = old & current
        result.merge!('service' => service, 'baseline_providers' => old, 'candidate_providers' => current,
          'removed_providers' => old - current, 'added_providers' => current - old,
          'provider_order_changed' => old.select { |value| common.include?(value) } != current.select { |value| common.include?(value) },
          'qualified_names' => ([service] + old + current).uniq.map { |value| value.tr('$', '.') },
          'structural_change' => old != current)
      elsif result['format'] == 'jvm_api_dump'
        old, current = api_entries(before), api_entries(after)
        removed, added = old - current, current - old
        result.merge!('removed_signatures' => removed, 'added_signatures' => added,
          'baseline_symbols' => old.flat_map { |entry| entry_symbols(entry) }.uniq,
          'candidate_symbols' => current.flat_map { |entry| entry_symbols(entry) }.uniq,
          'symbols' => (removed + added).flat_map { |entry| entry_symbols(entry) }.uniq,
          'qualified_names' => (removed + added).map { |entry| entry['owner'].tr('/$', '..') }.uniq,
          'structural_change' => !removed.empty? || !added.empty?)
      else
        raise Failure, 'unsupported_source_change_format'
      end
      result['state'] = 'complete'
      result
    rescue Failure, KeyError, TypeError, ArgumentError => error
      result ||= { 'format' => nil, 'symbols' => [], 'qualified_names' => [], 'structural_change' => false }
      result.merge('state' => 'incomplete', 'gaps' => Array(result['gaps']) + [error.is_a?(Failure) ? error.message : 'malformed_source_format_evidence'])
    end
  end
end
