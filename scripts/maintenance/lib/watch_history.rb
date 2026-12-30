# frozen_string_literal: true

require_relative 'watch'

module Maintenance
  module WatchHistory
    RUN_LIMIT = 20
    SNAPSHOT_ARTIFACT = 'compatibility-watch-state'
    module_function

    def lookup(repository:, branch:, current_run:, token:, fetcher: WatchHTTP.new)
      raise Failure, 'Invalid Actions history context' unless repository.match?(/\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\z/) && !branch.empty? && current_run.match?(/\A[1-9]\d*\z/)
      actions = 'https://api.github.com/repos/' + repository + '/actions'
      query = URI.encode_www_form('branch' => branch, 'status' => 'completed', 'per_page' => RUN_LIMIT)
      url = actions + '/workflows/dependency-compatibility.yml/runs?' + query
      response = fetcher.get(url, token: token)
      data = JSON.parse(response.fetch('body'))
      runs = data.fetch('workflow_runs')
      raise Failure, 'Invalid Actions run listing' unless runs.is_a?(Array) && runs.size <= RUN_LIMIT
      valid_runs = runs.all? do |run|
        run.is_a?(Hash) && %w[id run_number run_attempt].all? { |key| run[key].is_a?(Integer) && run[key].positive? } &&
          %w[path head_branch status event].all? { |key| run[key].is_a?(String) }
      end
      raise Failure, 'Malformed Actions run' unless valid_runs
      matching = runs.select do |run|
        run['id'].is_a?(Integer) && run['id'].positive? && run['id'].to_s != current_run && run['head_branch'] == branch && run['status'] == 'completed' &&
          run['path'] == '.github/workflows/dependency-compatibility.yml' && %w[schedule workflow_dispatch].include?(run['event'])
      end
      return { 'state' => 'initial', 'run_id' => '' } if matching.empty?

      newest_first = matching.sort_by { |run| run.values_at('run_number', 'run_attempt') }.reverse
      selected = newest_first.find { |run| snapshot_available?(actions, run.fetch('id'), fetcher, token) }
      return { 'state' => 'incomplete', 'run_id' => '' } unless selected

      { 'state' => 'found', 'run_id' => selected.fetch('id').to_s }
    rescue Failure, JSON::ParserError, KeyError, TypeError, ArgumentError, NoMethodError
      { 'state' => 'incomplete', 'run_id' => '' }
    end

    def snapshot_available?(actions, run_id, fetcher, token)
      query = URI.encode_www_form('name' => SNAPSHOT_ARTIFACT, 'per_page' => 2)
      response = fetcher.get("#{actions}/runs/#{run_id}/artifacts?#{query}", token: token)
      data = JSON.parse(response.fetch('body'))
      artifacts = data.fetch('artifacts')
      unless artifacts.is_a?(Array) && artifacts.size <= 1 && data.fetch('total_count').eql?(artifacts.size) &&
             artifacts.all? { |artifact| artifact.is_a?(Hash) && artifact['name'] == SNAPSHOT_ARTIFACT && [true, false].include?(artifact['expired']) }
        raise Failure, 'Invalid or ambiguous Actions snapshot artifact listing'
      end

      artifacts.any? && !artifacts.first.fetch('expired')
    end
    private_class_method :snapshot_available?

    def from_environment!
      result = lookup(repository: ENV.fetch('GITHUB_REPOSITORY'), branch: ENV.fetch('GITHUB_REF_NAME'),
                      current_run: ENV.fetch('GITHUB_RUN_ID'), token: ENV['GITHUB_TOKEN'])
      File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |file| result.each { |key, value| file.puts key + '=' + value } }
      puts JSON.generate(result)
    end
  end
end

Maintenance::WatchHistory.from_environment! if $PROGRAM_NAME == __FILE__
