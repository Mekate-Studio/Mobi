# frozen_string_literal: true

require_relative 'assessment_metro_history'

module Maintenance
  # The tagged compatibility table anchors the historical control. Later
  # publisher docs are bounded by Mobi's adoption of the exact Kotlin pair.
  module AssessmentMetroExactPair
    HISTORY = AssessmentMetroHistory
    API = HISTORY::API
    SOURCE = HISTORY::SOURCE
    REPOSITORY = HISTORY::REPOSITORY
    METRO = '1.5.0'
    KOTLIN = '2.5.0'
    CONTROL = '2.5.0-Beta2'
    THROUGH = '2026-12-25T18:19:20Z'
    DOC_LIMIT = 12
    RUN_LIMIT = 8
    JOB_LIMIT = 50
    CI = '.github/workflows/ci.yml'
    SELECTION = { 'mode' => 'historical_metro_exact_pair', 'component' => 'metro', 'metro' => METRO,
      'kotlin' => KOTLIN, 'control_kotlin' => CONTROL, 'through' => THROUGH }.freeze
    CONTEXT_FILES = [CI, '.github/workflows/check-kotlin-bootstrap.yml', 'gradle/libs.versions.toml', 'gradle.properties'].freeze
    RETRYABLE = /\Aprovider_(?:network_failure|rate_limit_backoff|retry_after_active|http_(?:429|5\d\d))\z/
    SHA = AssessmentReleaseIdentity::SHA
    module_function

    def collect(http, inventory, now:)
      unless inventory.fetch('baseline').values_at('metro', 'kotlin') == [METRO, KOTLIN]
        raise Failure, 'historical_metro_exact_pair_inventory_changed'
      end

      release = HISTORY.release(http, METRO, HISTORY::VERSIONS.index(METRO), now: now)
      tree = AssessmentToolchainHistory.tree(http, release.fetch('tree'), api: API)
      charge = [0]
      tagged = document(http, release.fetch('commit'), HISTORY::COMPATIBILITY_PATH, tree, charge)
      release_table = table(tagged)
      control = HISTORY.compatibility_row(tagged, METRO, CONTROL)
      unless control.values_at('state', 'listed_in_ci_tested_versions') == ['publisher_documented', true] &&
             release_table.dig('pair', 'state') == 'publisher_pair_unproven'
        raise Failure, 'historical_metro_beta2_control_changed'
      end

      sources = CONTEXT_FILES.map do |path|
        file = document(http, release.fetch('commit'), path, tree, charge)
        file.except('body').merge('version_mentions' => mentions(file.fetch('body')))
      end
      docs = observe { dated_tables(http, release, charge) }
      ci = observe { publisher_ci(http, release) }
      documented = docs.fetch('tables', []).select { |entry| entry.dig('pair', 'state') == 'publisher_documented' }
      tested = ci.fetch('runs', []).flat_map { |run| run.fetch('exact_successful_jobs') }
      verified = documented.any? || tested.any?
      { 'state' => verified ? 'complete' : 'incomplete', 'release' => release,
        'publisher_claim' => { 'metro' => METRO, 'kotlin' => KOTLIN, 'state' => verified ? 'verified' : 'open',
          'dated_compatibility_documents' => documented.map { |entry| entry.fetch('commit') },
          'publisher_ci_jobs' => tested.map { |job| job.fetch('url') } },
        'release_table' => release_table, 'beta2_control' => { 'documented_pair' => control,
          'final_version_result' => release_table.fetch('pair').fetch('state') },
        'release_test_configuration' => sources, 'dated_tables' => docs, 'publisher_ci' => ci,
        'gaps' => verified ? [] : ['historical_metro_exact_publisher_compatibility_unproven'] }
    rescue Failure => error
      { 'state' => 'incomplete', 'gaps' => [error.message] }
    rescue KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError
      { 'state' => 'incomplete', 'gaps' => ['historical_metro_exact_pair_evidence_invalid'] }
    end

    def observe
      yield
    rescue Failure => error
      raise if error.message.match?(RETRYABLE)

      { 'state' => 'unavailable', 'reason' => error.message }
    rescue KeyError, TypeError, ArgumentError, NoMethodError, JSON::ParserError
      { 'state' => 'unavailable', 'reason' => 'historical_metro_publisher_evidence_invalid' }
    end

    def document(http, commit, path, tree, charge)
      mode, sha = tree.fetch(path)
      raise Failure, 'historical_metro_exact_pair_regular_file_required' unless mode == '100644'

      AssessmentAuthorityDocuments.document(http, commit, path, charge, expected_blob: sha, api: API)
    end

    def mentions(text)
      text.scan(/(?<![\w.+-])2\.5\.0(?:-[A-Za-z0-9][A-Za-z0-9.-]*)?(?![\w.+-])/).uniq.sort
    end

    def table(doc)
      rows = doc.fetch('body').lines.filter_map do |line|
        cells = line.strip.delete_prefix('|').delete_suffix('|').split('|').map(&:strip)
        cells if cells.first == KOTLIN && cells.size >= 2
      end
      doc.except('body').merge('final_kotlin_rows' => rows, 'pair' => HISTORY.compatibility_row(doc, METRO, KOTLIN))
    end

    def dated_tables(http, release, charge)
      first = release.dig('publication', 'published_at')
      route = API + '/commits?' + URI.encode_www_form('sha' => 'main', 'path' => HISTORY::COMPATIBILITY_PATH,
        'since' => first, 'until' => THROUGH, 'per_page' => (DOC_LIMIT + 1).to_s, 'page' => '1')
      rows = http.get(route, max_bytes: 1024 * 1024)
      unless rows.is_a?(Array) && rows.size <= DOC_LIMIT && rows.all? { |row| row.is_a?(Hash) && row['sha'].to_s.match?(SHA) } &&
             rows.map { |row| row.fetch('sha') }.uniq.size == rows.size
        raise Failure, 'historical_metro_compatibility_history_incomplete_or_over_limit'
      end

      tables = rows.map do |row|
        sha = row.fetch('sha')
        tree = row.dig('commit', 'tree', 'sha')
        date = Time.iso8601(row.dig('commit', 'committer', 'date'))
        unless row.values_at('url', 'html_url') == [API + '/commits/' + sha, SOURCE + '/commit/' + sha] &&
               tree.to_s.match?(SHA) && date.between?(Time.iso8601(first), Time.iso8601(THROUGH))
          raise Failure, 'historical_metro_compatibility_history_identity_changed'
        end
        relation = if sha == release.fetch('commit')
          { 'relation' => 'identical' }
        else
          AssessmentToolchainHistory.comparison(http, release.fetch('commit'), sha, api: API)
        end
        unless %w[ahead identical].include?(relation['relation'])
          raise Failure, 'historical_metro_compatibility_history_lineage_unproven'
        end
        captured = AssessmentToolchainHistory.tree(http, tree, api: API)
        table(document(http, sha, HISTORY::COMPATIBILITY_PATH, captured, charge)).merge(
          'committed_at' => date.utc.iso8601, 'source_relation' => relation, 'tree' => tree)
      end
      { 'state' => 'collected', 'url' => route, 'tables' => tables }
    end

    def publisher_ci(http, release)
      revision = release.fetch('commit')
      route = API + '/actions/workflows/ci.yml/runs?' + URI.encode_www_form('head_sha' => revision,
        'per_page' => (RUN_LIMIT + 1).to_s, 'page' => '1')
      response = http.get(route, max_bytes: 512 * 1024)
      runs = complete_listing(response, 'workflow_runs', RUN_LIMIT, 'historical_metro_ci_runs')
      observations = runs.map do |run|
        number = run['id']
        valid_run = number.is_a?(Integer) && number.positive? &&
          run.values_at('head_sha', 'html_url', 'path') == [revision, SOURCE + "/actions/runs/#{number}", CI] &&
          run.dig('repository', 'full_name') == REPOSITORY && run.dig('head_repository', 'full_name') == REPOSITORY
        raise Failure, 'historical_metro_ci_run_identity_changed' unless valid_run

        result = run.slice('id', 'html_url', 'head_sha', 'path', 'status', 'conclusion', 'updated_at')
        if run.values_at('status', 'conclusion') == %w[completed success] && Time.iso8601(run.fetch('updated_at')) <= Time.iso8601(THROUGH)
          result.merge!(successful_jobs(http, run, revision))
        else
          result['exact_successful_jobs'] = []
        end
        result
      end
      { 'state' => 'collected', 'url' => route, 'runs' => observations }
    end

    def successful_jobs(http, run, revision)
      number = run.fetch('id')
      path = "#{API}/actions/runs/#{number}/jobs?filter=latest&per_page=#{JOB_LIMIT + 1}&page=1"
      jobs = complete_listing(http.get(path, max_bytes: 1024 * 1024), 'jobs', JOB_LIMIT, 'historical_metro_ci_jobs')
      accepted = jobs.filter_map do |job|
        id = job['id']
        unless id.is_a?(Integer) && id.positive? &&
               job.values_at('head_sha', 'run_id', 'html_url') == [revision, number, SOURCE + "/actions/runs/#{number}/job/#{id}"]
          raise Failure, 'historical_metro_ci_job_identity_changed'
        end
        job.slice('id', 'name').merge('url' => job.fetch('html_url')) if exact_test_job?(job)
      end
      { 'jobs_url' => path, 'job_count' => jobs.size, 'kotlin_version_mentions' => jobs.flat_map { |job| mentions(job.fetch('name')) }.uniq.sort,
        'exact_successful_jobs' => accepted }
    end

    def exact_test_job?(job, kotlin: KOTLIN)
      version = Regexp.escape(kotlin)
      name = job.fetch('name')
      job.values_at('status', 'conclusion') == %w[completed success] && mentions(name) == [kotlin] &&
        name.match?(/\bkotlin(?:\s+version)?\s*[=:]?\s*#{version}(?![\w.+-])/i) &&
        job.fetch('steps', []).any? do |step|
          step['conclusion'] == 'success' &&
            step.fetch('name').match?(/\A(?:(?:run|execute)\s+(?:[\w-]+\s+)*tests?|(?:(?:unit|integration|compiler|compatibility)\s+)?tests?)\z/i)
        end
    end

    def complete_listing(response, field, limit, failure)
      rows = response[field] if response.is_a?(Hash)
      unless rows.is_a?(Array) && rows.size <= limit && rows.size == response['total_count'] && rows.all? { |row| row.is_a?(Hash) } &&
             rows.map { |row| row['id'] }.uniq.size == rows.size
        raise Failure, failure + '_incomplete_or_over_limit'
      end
      rows
    end

    def catalog(result)
      release = result['release']
      { 'state' => release ? 'collected' : 'incomplete', 'repository' => REPOSITORY, 'baseline' => METRO,
        'releases' => release ? [{ 'version' => METRO, 'channel' => 'stable', 'publication' => release.fetch('publication') }] : [],
        'gaps' => result.fetch('gaps') }
    end

    def verify!(source, report, directory)
      unless report['selection'] == SELECTION && report['assessment_prerequisite_complete'] == false &&
             report.dig('coverage', 'qualification_limit') == 0 &&
             report.fetch('provider_evidence').all? { |row| row.fetch('url').start_with?(API + '/') && HISTORY.official_receipt?(row) }
        raise Failure, 'Historical Metro exact pair scope or provider transport changed'
      end

      reader, now = AssessmentToolchainCatalog.verification_input(report, directory, metro_history: SELECTION)
      result = collect(reader, AssessmentInventory.capture(source), now: now)
      unless reader.replayed? && report['metro_exact_pair'] == result && report['catalogs'] == { 'metro' => catalog(result) }
        raise Failure, 'Historical Metro exact pair evidence does not replay'
      end
    end
  end
end
