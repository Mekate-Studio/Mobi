# frozen_string_literal: true

require 'base64'
require_relative 'assessment_jetbrains_delivery'

module Maintenance
  # The ordinary verifier discovers claims from selected archives. These
  # publisher-specific recipes describe packaging that cannot be inferred
  # from a Maven coordinate or an apparent matching namespace alone.
  module AssessmentEmbeddedPackaging
    KOTLIN_PLUGIN = 'org.jetbrains.kotlin:kotlin-gradle-plugin'
    KOTLIN_RELOCATION = 'repo/gradle-build-conventions/buildsrc-compat/src/main/kotlin/embeddable.kt'
    PROTOBUF = { 'group' => 'com.google.protobuf', 'name' => 'protobuf-java', 'version' => '2.6.1' }.freeze
    KOTLIN_FORK = { 'group' => 'org.jetbrains.kotlin', 'name' => 'protobuf-lite', 'version' => '2.6.1-2' }.freeze
    JETBRAINS_SUFFIX = '/org/jetbrains/kotlin/protobuf-lite/2.6.1-2/protobuf-lite-2.6.1-2.jar'
    JETBRAINS_REGISTRY = 'https://packages.jetbrains.team/maven/p/kt/kotlin-dependencies' + JETBRAINS_SUFFIX
    JETBRAINS_DELIVERY_PATH = '/1104134873431408896/maven/8499255568934602162' + JETBRAINS_SUFFIX
    JETBRAINS_RECEIPT = { 'status' => 307, 'host' => AssessmentJetBrainsDelivery::HOST,
      'path' => JETBRAINS_DELIVERY_PATH, 'physical_requests' => 2 }.freeze
    SLF4J_BRIDGE = { 'group' => 'org.slf4j', 'name' => 'log4j-over-slf4j' }.freeze
    LOG4J_SOURCE = { 'group' => 'log4j', 'name' => 'log4j', 'version' => '1.2.17' }.freeze
    MAX_BODY = 1024 * 1024
    module_function

    def overlaid_dependency(wrapper, claim)
      return unless wrapper && wrapper['group'] == 'com.android.tools.external.com-intellij'
      return KOTLIN_FORK if wrapper['name'] == 'kotlin-compiler' && claim == PROTOBUF
      return LOG4J_SOURCE if wrapper['name'] == 'intellij-core' && claim.slice('group', 'name') == SLF4J_BRIDGE

      nil
    end

    def advisory_leads(selections)
      selections.flat_map do |archive|
        archive.fetch('claims').filter_map { |claim| overlaid_dependency(archive['publisher_wrapper'], claim) }
      end.uniq
    end

    def kotlin_plugin(row)
      matched = /\Akotlin-gradle-plugin-(\d+\.\d+\.\d+)\.jar\z/.match(File.basename(row.fetch('path')))
      return unless matched

      group, name = KOTLIN_PLUGIN.split(':', 2)
      { 'group' => group, 'name' => name, 'version' => matched[1] }
    end

    def kotlin_literals(http, row, retained_sources, max_age)
      wrapper = kotlin_plugin(row)
      return unless wrapper

      jar = AssessmentCompilerPlugins.artifact_url(wrapper)
      url = jar.delete_suffix('.jar') + '.module'
      module_body, module_receipt, _, _ = AssessmentEmbeddedClasses.publisher_body(http, url, retained_sources, max_age, max_bytes: 256 * 1024)
      coordinates = JSON.parse(module_body)
      component = coordinates.fetch('component')
      return unless component.values_at('group', 'module', 'version') == wrapper.values_at('group', 'name', 'version')

      files = coordinates.fetch('variants').flat_map { |variant| variant.fetch('files', []) }.uniq
      selected_id = row.fetch('identity')
      candidates = files.select do |entry|
        entry.values_at('url', 'name', 'sha256', 'size') ==
          [File.basename(jar), File.basename(jar), selected_id.fetch('sha256'), selected_id.fetch('bytes')]
      end
      return unless candidates.one?

      source_url = "https://api.github.com/repos/JetBrains/kotlin/contents/#{KOTLIN_RELOCATION}?ref=v#{wrapper.fetch('version')}"
      source_body, source_receipt, _, _ = AssessmentEmbeddedClasses.publisher_body(http, source_url, retained_sources, max_age, max_bytes: 128 * 1024)
      item = JSON.parse(source_body)
      return unless item.values_at('path', 'type', 'encoding') == [KOTLIN_RELOCATION, 'file', 'base64']

      source = Base64.strict_decode64(item.fetch('content').delete("\n"))
      return unless item['size'] == source.bytesize && item['sha'] == Digest::SHA1.hexdigest("blob #{source.bytesize}\0" + source)

      return unless source.include?('const val kotlinEmbeddableRootPackage = "org.jetbrains.kotlin"') &&
        source.include?('relocate(it, "$kotlinEmbeddableRootPackage.$it")') && source.include?('configureEmbeddableCompilerRelocation(withJavaxInject = false)')

      list = source[/val packagesToRelocate\s*=\s*listOf\(([^)]{1,2048})\)/m, 1]
      return unless list && list.match?(/\A\s*(?:"[A-Za-z0-9_.]+",\s*)+\z/)

      roots = list.scan(/"([A-Za-z0-9_.]+)"/).flatten
      return unless roots.size.between?(1, 16) && roots.uniq == roots

      { 'roots' => roots.map { |root| root.tr('.', '/') + '/' }, 'wrapper_url' => jar,
        'module_receipt_sha256' => Maintenance.digest(module_receipt), 'packaging_source_receipt_sha256' => Maintenance.digest(source_receipt),
        'packaging_source_sha256' => Digest::SHA256.hexdigest(source), 'packaging_source_url' => source_url }
    rescue Failure, KeyError, TypeError, ArgumentError, JSON::ParserError
      nil
    end

    def protobuf(http, retained_sources, max_age)
      _, receipt, path, _ = AssessmentEmbeddedClasses.publisher_body(http, JETBRAINS_REGISTRY, retained_sources, max_age,
        max_bytes: MAX_BODY, redirect: JETBRAINS_RECEIPT)
      [path, { 'publisher_url' => JETBRAINS_REGISTRY, 'publisher_receipt_sha256' => Maintenance.digest(receipt),
        'publisher_identity' => receipt.slice('sha256', 'bytes') }]
    end

    def log4j(http, context, retained_sources, max_age)
      url = AssessmentCompilerPlugins.artifact_url(LOG4J_SOURCE)
      source_url = url.delete_suffix('.jar') + '-sources.jar'
      _, original_receipt, original_path, _ = AssessmentEmbeddedClasses.publisher_body(http, url, retained_sources, max_age, max_bytes: MAX_BODY)
      _, source_receipt, source_path, _ = AssessmentEmbeddedClasses.publisher_body(http, source_url, retained_sources, max_age, max_bytes: MAX_BODY)
      source_entry = 'org/apache/log4j/Level.java'
      source_args = [source_path, *source_receipt.values_at('sha256', 'bytes').map(&:to_s), source_entry]
      out, _, status = Open3.capture3({ 'PYTHONDONTWRITEBYTECODE' => '1' }, '/usr/bin/python3',
        AssessmentEmbeddedClasses::SOURCE, '--source-entry', *source_args, binmode: true)
      return unless status.success? && out.bytesize <= 128 * 1024

      source = JSON.parse(out)
      class_header = 'public class Level'
      return unless source.is_a?(String) && source.scan(class_header).one? && http.remaining_seconds > 5

      # IntelliJ's copy adds these two class annotations. Recompile the
      # publisher source with those exact additions and compare its full model.
      annotated = source.sub(class_header, "@Deprecated\n@org.jetbrains.annotations.ApiStatus.ScheduledForRemoval\n#{class_header}")
      java_home = context.fetch('java_home')
      Dir.mktmpdir('mobi-log4j-source-') do |raw|
        directory = File.realpath(raw)
        level = File.join(directory, 'Level.java')
        markers = File.join(directory, 'ApiStatus.java')
        classes = File.join(directory, 'classes')
        jar = File.join(directory, 'compiled.jar')
        File.binwrite(level, annotated)
        File.write(markers, <<~JAVA)
          package org.jetbrains.annotations;
          import java.lang.annotation.Retention;
          import java.lang.annotation.RetentionPolicy;
          public final class ApiStatus {
              @Retention(RetentionPolicy.CLASS)
              public @interface ScheduledForRemoval {}
          }
        JAVA
        Dir.mkdir(classes)
        commands = [
          [File.join(java_home, 'bin/javac'), '--release', '8', '-proc:none', '-encoding', 'UTF-8',
            '-cp', original_path, '-d', classes, markers, level],
          [File.join(java_home, 'bin/jar'), '--create', '--file', jar, '-C', classes, 'org/apache/log4j/Level.class']
        ]
        return unless commands.each_with_index.all? do |command, index|
          timeout = [http.remaining_seconds, 10].min
          timeout.positive? && Maintenance.run(command, cwd: directory, env: {}, log: File.join(directory, "compile-#{index}.log"), timeout: timeout).success?
        end

        yield jar, { 'publisher_url' => url, 'publisher_receipt_sha256' => Maintenance.digest(original_receipt),
          'source_url' => source_url, 'source_receipt_sha256' => Maintenance.digest(source_receipt),
          'source_file_sha256' => Digest::SHA256.hexdigest(source) }
      end
    rescue Failure, KeyError, JSON::ParserError, SystemCallError
      nil
    end
  end
end
