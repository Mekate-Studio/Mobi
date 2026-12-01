# frozen_string_literal: true

require_relative 'core'
require 'strscan'

module Maintenance
  # A structural subset, with no code generation or generated-owner inference.
  class AssessmentProto
    MAX_TOKENS = 16_384
    MAX_DEPTH = 32
    MAX_RECORDS = 2000
    MAX_RECORD_BYTES = 256 * 1024
    MAX_NAME_BYTES = 128
    MAX_OWNER_BYTES = 1024
    FILE_OPTIONS = %w[java_package java_outer_classname java_multiple_files java_string_check_utf8 optimize_for go_package csharp_namespace objc_class_prefix].freeze
    BOOL_OPTIONS = %w[java_multiple_files java_string_check_utf8 packed deprecated lazy weak allow_alias].freeze

    def initialize(text)
      scanner = StringScanner.new(text)
      @tokens = []
      until scanner.eos?
        next if scanner.scan(/\s+|\/\/[^\r\n]*|\/\*.*?\*\//m)
        token = if (value = scanner.scan(/"(?:[^"\\\r\n]|\\["\\bfnrt])*"/))
                  ['string', JSON.parse(value)]
                elsif (value = scanner.scan(/[A-Za-z_][A-Za-z0-9_]*/))
                  ['identifier', value]
                elsif (value = scanner.scan(/-?(?:0|[1-9][0-9]*)/))
                  ['integer', Integer(value, 10)]
                elsif (value = scanner.scan(/[{};=.\[\],]/))
                  [value, value]
                else
                  raise Failure, 'unsupported_protobuf_token'
                end
        @tokens << token
        raise Failure, 'protobuf_token_limit' if @tokens.size > MAX_TOKENS
      end
      @index = 0; @records = []; @record_bytes = 0; @definitions = {}; @ordinals = Hash.new(0)
    end

    def take(kind = nil, value = nil)
      token = @tokens[@index]
      raise Failure, 'unsupported_protobuf_schema_syntax' unless token && (!kind || token[0] == kind) && (!value || token[1] == value)
      @index += 1
      token[1]
    end

    def at?(value)
      @tokens[@index] && @tokens[@index][1] == value && @tokens[@index][0] != 'string'
    end

    def accept(value)
      return false unless at?(value)
      @index += 1
      true
    end

    def name
      value = take('identifier')
      raise Failure, 'protobuf_name_limit' if value.bytesize > MAX_NAME_BYTES
      raise Failure, 'unsupported_protobuf_schema_syntax' if %w[message enum option import service rpc extend extensions oneof map reserved group syntax edition package].include?(value)
      value
    end

    def qualified
      prefix = accept('.') ? '.' : ''
      value = prefix + name
      while accept('.')
        value += '.' + name
        raise Failure, 'protobuf_owner_limit' if value.bytesize > MAX_OWNER_BYTES
      end
      value
    end

    def add(record)
      @record_bytes += JSON.generate(record).bytesize
      raise Failure, 'protobuf_record_byte_limit' if @record_bytes > MAX_RECORD_BYTES
      @records << record
      raise Failure, 'source_format_entry_limit' if @records.size > MAX_RECORDS
    end

    def literal
      kind = @tokens[@index]&.first
      raise Failure, 'unsupported_protobuf_literal' unless %w[string identifier integer].include?(kind)
      value = take(kind)
      if kind == 'integer'
        raise Failure, 'protobuf_integer_range' unless value.between?(-(2**63), 2**64 - 1)
        value = value.to_s # JSON consumers must not round 64-bit defaults.
      end
      { 'kind' => kind, 'value' => value }
    end

    def option(allowed)
      key = name
      raise Failure, 'unsupported_protobuf_option' unless allowed.include?(key)
      take('=')
      value = literal
      if BOOL_OPTIONS.include?(key)
        raise Failure, 'unsupported_protobuf_option_value' unless value['kind'] == 'identifier' && %w[true false].include?(value['value'])
      elsif key == 'optimize_for'
        raise Failure, 'unsupported_protobuf_option_value' unless value['kind'] == 'identifier' && %w[SPEED CODE_SIZE LITE_RUNTIME].include?(value['value'])
      elsif key != 'default'
        raise Failure, 'unsupported_protobuf_option_value' unless value['kind'] == 'string'
      end
      [key, value]
    end

    def options(allowed)
      values = {}
      return values unless accept('[')
      loop do
        key, value = option(allowed)
        raise Failure, 'duplicate_protobuf_option' if values.key?(key)
        values[key] = value
        break unless accept(',')
      end
      take(']')
      values.sort.to_h
    end

    def field(owner, ordinal, label, names, numbers, oneof: nil)
      type = qualified
      field = name; take('='); number = take('integer')
      raise Failure, 'protobuf_field_number_range' unless number.between?(1, 536_870_911) && !number.between?(19_000, 19_999)
      raise Failure, 'duplicate_protobuf_field' if names[field] || numbers[number]
      names[field] = true; numbers[number] = true
      attributes = options(%w[default packed deprecated lazy weak json_name])
      raise Failure, 'unsupported_protobuf_proto3_default' if @dialect == 'proto3' && attributes.key?('default')
      raise Failure, 'unsupported_protobuf_oneof_default' if oneof && attributes.key?('default')
      record = { 'kind' => 'field', 'owner' => owner, 'name' => field, 'number' => number, 'type' => type,
        'label' => label, 'ordinal' => ordinal, 'options' => attributes }
      record['oneof'] = oneof if oneof
      add(record)
      take(';')
      ordinal + 1
    end

    def declaration(parent, depth)
      raise Failure, 'protobuf_depth_limit' if depth > MAX_DEPTH
      kind = take('identifier')
      local = name
      owner = [parent, local].reject(&:empty?).join('.')
      raise Failure, 'protobuf_owner_limit' if owner.bytesize > MAX_OWNER_BYTES
      raise Failure, 'duplicate_protobuf_declaration' if @definitions[owner]
      @definitions[owner] = true
      ordinal = @ordinals[parent]; @ordinals[parent] += 1
      add('kind' => kind, 'owner' => owner, 'ordinal' => ordinal)
      take('{')
      names = {}; numbers = {}; count = 0; groups = 0; settings = {}
      until accept('}')
        next if accept(';')
        if kind == 'message' && (at?('message') || at?('enum'))
          declaration(owner, depth + 1)
        elsif kind == 'message' && accept('oneof')
          raise Failure, 'protobuf_depth_limit' if depth + 1 > MAX_DEPTH
          group = name
          raise Failure, 'duplicate_protobuf_field' if names[group]
          names[group] = true
          add('kind' => 'oneof', 'owner' => owner, 'name' => group, 'ordinal' => groups)
          groups += 1
          take('{')
          until accept('}')
            next if accept(';')
            raise Failure, 'unsupported_protobuf_oneof_label' if %w[optional required repeated].any? { |label| at?(label) }
            # Alternatives retain the containing message's tag/name namespace.
            count = field(owner, count, 'oneof', names, numbers, oneof: group)
          end
        elsif accept('option')
          key, value = option(kind == 'enum' ? %w[allow_alias deprecated] : %w[deprecated])
          raise Failure, 'duplicate_protobuf_option' if settings.key?(key)
          settings[key] = value
          add('kind' => 'option', 'owner' => owner, 'name' => key, 'value' => value)
          take(';')
        elsif kind == 'message'
          label = %w[optional required repeated].find { |word| accept(word) } || 'implicit'
          raise Failure, 'unsupported_protobuf_field_label' if @dialect == 'proto2' && label == 'implicit' || @dialect == 'proto3' && label == 'required'
          count = field(owner, count, label, names, numbers)
        elsif kind == 'enum'
          value = name; take('='); number = take('integer')
          raise Failure, 'protobuf_enum_number_range' unless number.between?(-(2**31), 2**31 - 1)
          raise Failure, 'duplicate_protobuf_enum_value' if names[value]
          raise Failure, 'protobuf_proto3_enum_default' if @dialect == 'proto3' && count.zero? && number != 0
          names[value] = true; numbers[number] = (numbers[number] || 0) + 1
          add('kind' => 'enum_value', 'owner' => owner, 'name' => value, 'number' => number,
            'ordinal' => count, 'options' => options(%w[deprecated]))
          take(';'); count += 1
        else
          raise Failure, 'unsupported_protobuf_schema_syntax'
        end
      end
      if kind == 'enum'
        raise Failure, 'protobuf_empty_enum' if count.zero?
        raise Failure, 'protobuf_enum_alias_unapproved' if numbers.values.any? { |n| n > 1 } && settings.dig('allow_alias', 'value') != 'true'
      end
    end

    def parse
      @dialect = 'proto2'
      if accept('syntax')
        take('='); @dialect = take('string'); take(';')
      end
      raise Failure, 'unsupported_protobuf_dialect' unless %w[proto2 proto3].include?(@dialect)
      add('kind' => 'syntax', 'value' => @dialect)
      package = ''; packaged = false; started = false; settings = {}
      while @index < @tokens.size
        next if accept(';')
        if !started && accept('package')
          raise Failure, 'duplicate_protobuf_package' if packaged
          package = qualified; packaged = true
          raise Failure, 'unsupported_protobuf_package' if package.start_with?('.')
          add('kind' => 'package', 'name' => package); take(';')
        elsif !started && accept('option')
          key, value = option(FILE_OPTIONS)
          raise Failure, 'duplicate_protobuf_option' if settings[key]
          settings[key] = value
          add('kind' => 'option', 'owner' => '', 'name' => key, 'value' => value); take(';')
        elsif at?('message') || at?('enum')
          started = true
          declaration(package, 1)
        else
          raise Failure, 'unsupported_protobuf_schema_syntax'
        end
      end
      @records.sort_by { |record| JSON.generate(record) }
    end
  end
end
