# frozen_string_literal: true

require_relative 'core'
require 'yaml'

module Maintenance
  module AssessmentKotlinTuple
    EXPORTER = 'tools/swift-export/module.yaml'
    COMPANIONS = %w[swift-export-embeddable kotlin-native-utils kotlin-compiler-embeddable].freeze
    module_function

    def read(source, path)
      raise Failure, 'kotlin_tuple_missing_input' unless source.files.key?(path)
      full = File.join(source.root, path)
      raise Failure, 'kotlin_tuple_unsafe_input' unless File.file?(full) && File.realpath(full) == full
      raise Failure, 'kotlin_tuple_input_limit' if File.size(full) > 256 * 1024
      text = File.read(full, encoding: 'UTF-8')
      raise Failure, 'kotlin_tuple_source_drift' unless Digest::SHA256.hexdigest(text) == source.files[path]['sha256']
      raise Failure, 'kotlin_tuple_input_limit' unless text.valid_encoding? && text.bytesize <= 256 * 1024
      tree = YAML.parse_stream(text)
      raise Failure, 'kotlin_tuple_yaml_documents' unless tree.children.size == 1
      visit(tree) do |node|
        raise Failure, 'kotlin_tuple_yaml_alias' if node.is_a?(Psych::Nodes::Alias)
        next unless node.is_a?(Psych::Nodes::Mapping)
        keys = node.children.each_slice(2).map(&:first)
        raise Failure, 'kotlin_tuple_yaml_keys' unless keys.all? { |key| key.is_a?(Psych::Nodes::Scalar) && key.value != '<<' } && keys.map(&:value).uniq.size == keys.size
      end
      data = YAML.safe_load(text, aliases: false)
      raise Failure, 'kotlin_tuple_yaml_mapping' unless data.is_a?(Hash)
      [text, data, tree.children.first.root]
    rescue Psych::Exception, ArgumentError
      raise Failure, 'kotlin_tuple_yaml_unsupported'
    rescue SystemCallError
      raise Failure, 'kotlin_tuple_input_unavailable'
    end

    def visit(node, &block)
      block.call(node)
      Array(node.children).each { |child| visit(child, &block) }
    end

    def field(node, key)
      return unless node.is_a?(Psych::Nodes::Mapping)
      node.children.each_slice(2).find { |name, _| name.value == key }&.last
    end

    def prepare(source, baseline, version)
      _, project, = read(source, 'project.yaml')
      raise Failure, 'kotlin_tuple_project_layout' unless project.keys == ['modules']
      modules = project['modules']
      raise Failure, 'kotlin_tuple_module_list' unless modules.is_a?(Array) && modules.size.between?(1, 128) &&
        modules.all? { |name| name.is_a?(String) && name.match?(%r{\A[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*\z}) } && modules.uniq == modules
      paths = modules.map { |name| name + '/module.yaml' }.sort
      raise Failure, 'kotlin_tuple_module_coverage' unless paths.include?(EXPORTER) && paths == source.files.keys.grep(%r{(?:^|/)module\.yaml\z}).sort
      # Compiler and exporter are one candidate. A partial edit produces a
      # harness mismatch, not meaningful qualification of the Kotlin release.
      paths.map do |path|
        text, data, tree = read(source, path)
        compiler = field(field(field(tree, 'settings'), 'kotlin'), 'version')
        versions = []; coordinates = []
        visit(tree) do |node|
          if node.is_a?(Psych::Nodes::Mapping)
            raise Failure, 'kotlin_tuple_template_unsupported' if node.children.each_slice(2).any? { |key, _| key.value == 'apply' }
            node.children.each_slice(2) { |key, child| versions << field(child, 'version') if (key.value == 'kotlin' || key.value.start_with?('kotlin@')) && field(child, 'version') }
          end
          coordinates << node if node.is_a?(Psych::Nodes::Scalar) && node.value.start_with?('org.jetbrains.kotlin:')
        end
        raise Failure, 'kotlin_tuple_compiler_selection' unless compiler.is_a?(Psych::Nodes::Scalar) && compiler.value == baseline && versions == [compiler]
        replacements = [compiler]
        expected = Marshal.load(Marshal.dump(data))
        expected['settings']['kotlin']['version'] = version
        if path == EXPORTER
          deps = field(tree, 'dependencies')
          wanted = COMPANIONS.map { |id| "org.jetbrains.kotlin:#{id}:#{baseline}" }
          raise Failure, 'kotlin_tuple_exporter_dependencies' unless deps.is_a?(Psych::Nodes::Sequence) &&
            coordinates.map(&:value).sort == wanted.sort && coordinates.all? { |node| deps.children.include?(node) }
          replacements += coordinates
          expected['dependencies'] = expected['dependencies'].map { |dependency| wanted.include?(dependency) ? dependency.sub(/#{Regexp.escape(baseline)}\z/, version) : dependency }
        else
          raise Failure, 'kotlin_tuple_unknown_compiler_dependency' unless coordinates.empty?
        end
        lines = text.lines
        replacements.sort_by { |node| [node.start_line, node.start_column] }.reverse_each do |node|
          raise Failure, 'kotlin_tuple_scalar_layout' unless node.start_line == node.end_line
          line = lines.fetch(node.start_line)
          span = line[node.start_column...node.end_column]
          updated = span.sub(/#{Regexp.escape(baseline)}(?=["']?\z)/, version)
          raise Failure, 'kotlin_tuple_scalar_layout' if span == updated
          line[node.start_column...node.end_column] = updated
        end
        after = lines.join
        # Parse equality catches accidental edits to similarly named settings,
        # dependency scopes or comments masquerading as active declarations.
        raise Failure, 'kotlin_tuple_unexpected_edit' unless YAML.safe_load(after, aliases: false) == expected
        { 'path' => path, 'before_sha256' => source.files.fetch(path).fetch('sha256'),
          'content' => after, 'after_sha256' => Digest::SHA256.hexdigest(after) }
      end
    end
  end
end
