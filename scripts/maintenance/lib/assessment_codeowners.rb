# frozen_string_literal: true

require_relative 'core'
require 'strscan'

module Maintenance
  module AssessmentSpaceCodeowners
    MAX_PATTERN = 1024
    MAX_OWNER = 256
    MAX_OWNERS = 64
    MAX_RECORD_BYTES = 1024 * 1024
    module_function

    def parse(text, max_entries:)
      raise Failure, 'space_codeowners_control_character' if text.match?(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/)
      entries = []; bytes = 0
      text.split(/\r\n|\n|\r/).each do |line|
        scanner = StringScanner.new(line)
        scanner.skip(/[ \t]*/)
        next if scanner.eos? || scanner.peek(1) == '#'
        pattern = scanner.scan(/[^ \t]+/)
        raise Failure, 'space_codeowners_unsupported_pattern' unless pattern && pattern.bytesize <= MAX_PATTERN &&
          pattern.match?(%r{\A[A-Za-z0-9_./*?+\-]+\z}) && !pattern.include?('//') && (pattern.split('/') & %w[. ..]).empty?
        owners = []
        until scanner.eos?
          raise Failure, 'space_codeowners_token_separator' unless scanner.skip(/[ \t]+/)
          break if scanner.eos? || scanner.peek(1) == '#'
          quoted = scanner.peek(1) == '"'
          if quoted
            raise Failure, 'space_codeowners_unsupported_owner' unless scanner.scan(/"([^"\\]*)"/)
            name = scanner[1]
          else
            name = scanner.scan(/[^ \t]+/)
            raise Failure, 'space_codeowners_unsupported_owner' unless name&.match?(/\A[A-Za-z0-9][A-Za-z0-9_.@+\-]*\z/)
          end
          raise Failure, 'space_codeowners_owner_limit' unless name.bytesize <= MAX_OWNER && !name.strip.empty?
          owners << { 'name' => name, 'quoted' => quoted }
          raise Failure, 'space_codeowners_owner_limit' if owners.size > MAX_OWNERS
        end
        # Retain token absence literally. Empty lists do not establish that
        # Space accepts the policy or treats the pattern as an exclusion.
        entry = { 'pattern' => pattern, 'owners' => owners }
        bytes += JSON.generate(entry).bytesize
        raise Failure, 'space_codeowners_record_byte_limit' if bytes > MAX_RECORD_BYTES
        entries << entry
        raise Failure, 'source_format_entry_limit' if entries.size > max_entries
      end
      entries
    end

    def difference(left, right)
      remaining = right.tally
      left.reject do |entry|
        next false unless remaining.fetch(entry, 0).positive?
        remaining[entry] -= 1
        true
      end
    end

    def analyze(before, after, max_entries:)
      old, current = [before, after].map { |text| parse(text, max_entries: max_entries) }
      # Space is last-match-wins. Sets lose precedence and duplicate occurrences;
      # retain complete ordered declarations without pretending to evaluate globs.
      { 'baseline_rules' => old, 'candidate_rules' => current,
        'removed_rules' => difference(old, current), 'added_rules' => difference(current, old),
        'structural_change' => old != current, 'precedence' => 'last_matching_rule_wins',
        'scope' => 'upstream_review_routing_declarations', 'pattern_matching' => 'not_evaluated',
        'interpretation' => 'structural_declarations_only', 'policy_validity' => 'not_established',
        'effective_routing' => 'not_evaluated',
        'ownerless_declarations' => { 'baseline' => old.count { |rule| rule['owners'].empty? },
          'candidate' => current.count { |rule| rule['owners'].empty? } },
        'ownerless_semantics' => (old + current).any? { |rule| rule['owners'].empty? } ? 'not_interpreted' : 'not_applicable',
        'identity_resolution' => 'not_performed', 'runtime_ownership_proven' => false,
        'limits' => { 'pattern_bytes' => MAX_PATTERN, 'owner_bytes' => MAX_OWNER, 'owners_per_rule' => MAX_OWNERS, 'record_bytes_per_endpoint' => MAX_RECORD_BYTES } }
    end
  end
end
