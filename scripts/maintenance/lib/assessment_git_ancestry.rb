# frozen_string_literal: true

require_relative 'assessment_release_identity'

module Maintenance
  # The compare API can be unavailable for valid Git commits. Use the same
  # provider ledger to retrieve a closed parent graph from the exact endpoints.
  # A page boundary, missing parent or inconsistent identity cannot prove roots.
  module AssessmentGitAncestry
    SHA = AssessmentReleaseIdentity::SHA
    PAGE_SIZE = 100
    MAX_PAGES = 32
    MAX_PAGE_BYTES = 2 * 1024 * 1024
    module_function

    def compare(http, api, before, after)
      left, right = [before, after].map { |endpoint| collect(http, api, endpoint) }
      common = left.keys & right.keys
      unless common.all? { |sha| left.fetch(sha) == right.fetch(sha) }
        raise Failure, 'git_ancestry_shared_commit_changed'
      end

      left_only = left.size - common.size
      right_only = right.size - common.size
      relation = if common.empty?
        'unrelated'
      elsif left_only.zero? && right_only.zero?
        'identical'
      elsif left_only.zero?
        'ahead'
      elsif right_only.zero?
        'behind'
      else
        'diverged'
      end
      common_parents = common.flat_map { |sha| left.fetch(sha).fetch('parents') }.uniq
      { 'relation' => relation, 'merge_bases' => (common - common_parents).sort,
        'baseline_only_commits' => left_only, 'candidate_only_commits' => right_only,
        'shared_commits' => common.size, 'method' => 'official_git_parent_graph',
        'limits' => { 'pages_per_endpoint' => MAX_PAGES, 'commits_per_page' => PAGE_SIZE, 'bytes_per_page' => MAX_PAGE_BYTES },
        'graphs' => { 'baseline' => summary(left, before), 'candidate' => summary(right, after) } }
    end

    def collect(http, api, endpoint)
      head, tree = endpoint.values_at('commit', 'tree')
      unless [head, tree].all? { |value| value.is_a?(String) && value.match?(SHA) }
        raise Failure, 'git_ancestry_endpoint_invalid'
      end

      nodes = {}
      pending = { head => true }
      1.upto(MAX_PAGES) do |page|
        rows = http.get("#{api}/commits?sha=#{head}&per_page=#{PAGE_SIZE}&page=#{page}",
          max_bytes: MAX_PAGE_BYTES, seconds: 20)
        unless rows.is_a?(Array) && rows.size <= PAGE_SIZE
          raise Failure, 'git_ancestry_page_invalid'
        end
        if page == 1 && (!rows.first.is_a?(Hash) || rows.first['sha'] != head)
          raise Failure, 'git_ancestry_endpoint_changed'
        end

        rows.each do |row|
          sha, entry = node(api, row)
          raise Failure, 'git_ancestry_duplicate_commit' if nodes.key?(sha)

          nodes[sha] = entry
          pending.delete(sha)
          entry.fetch('parents').each { |parent| pending[parent] = true unless nodes.key?(parent) }
        end
        if page == 1 && nodes.fetch(head).fetch('tree') != tree
          raise Failure, 'git_ancestry_endpoint_tree_changed'
        end
        if pending.empty?
          verify_closed_graph(nodes, head)
          return nodes
        end
        raise Failure, 'git_ancestry_parent_history_incomplete' if rows.size < PAGE_SIZE
      end
      raise Failure, 'git_ancestry_page_limit'
    end

    def node(api, row)
      unless row.is_a?(Hash) && row['commit'].is_a?(Hash)
        raise Failure, 'git_ancestry_commit_record_invalid'
      end

      sha, parents = row.values_at('sha', 'parents')
      tree = row.dig('commit', 'tree')
      unless sha.is_a?(String) && sha.match?(SHA) && row['url'] == "#{api}/commits/#{sha}" &&
             tree.is_a?(Hash) && tree['sha'].is_a?(String) && tree['sha'].match?(SHA) && tree['url'] == "#{api}/git/trees/#{tree['sha']}" &&
             parents.is_a?(Array) && parents.size <= 32
        raise Failure, 'git_ancestry_commit_record_invalid'
      end

      ids = parents.map do |parent|
        id = parent['sha'] if parent.is_a?(Hash)
        unless id.is_a?(String) && id.match?(SHA) && parent['url'] == "#{api}/commits/#{id}"
          raise Failure, 'git_ancestry_parent_invalid'
        end
        id
      end
      raise Failure, 'git_ancestry_parent_invalid' unless ids.uniq.size == ids.size && !ids.include?(sha)

      [sha, { 'tree' => tree.fetch('sha'), 'parents' => ids }]
    end

    def verify_closed_graph(nodes, head)
      children = Hash.new(0)
      nodes.each_value do |node|
        node.fetch('parents').each { |parent| children[parent] += 1 }
      end
      tips = nodes.keys.reject { |sha| children.key?(sha) }
      raise Failure, 'git_ancestry_unrelated_page_rows' unless tips == [head]

      visited = 0
      until tips.empty?
        visited += 1
        nodes.fetch(tips.pop).fetch('parents').each do |parent|
          children[parent] -= 1
          tips << parent if children[parent].zero?
        end
      end
      raise Failure, 'git_ancestry_cycle_or_unreachable_commit' unless visited == nodes.size
    end

    def summary(nodes, endpoint)
      endpoint.slice('commit', 'tree').merge('commit_count' => nodes.size,
        'roots' => nodes.keys.select { |sha| nodes.fetch(sha).fetch('parents').empty? }.sort,
        'graph_sha256' => Maintenance.digest(nodes))
    end
  end
end
