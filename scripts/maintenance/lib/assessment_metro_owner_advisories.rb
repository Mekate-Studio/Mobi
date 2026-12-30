# frozen_string_literal: true

require_relative 'assessment_metro_embedded_replay'

module Maintenance
  # Join verified owners to exact OSV query positions. Responses keep their
  # original request bodies and timestamps even when the owner set changes.
  class AssessmentMetroOwnerAdvisories
    PHASES = AssessmentMetroEmbeddedReplay::PHASES
    BOOTSTRAP = AssessmentToolchainBootstrapReplay
    REFRESH = AssessmentMetroSecurityRefresh
    STORE = '.maintenance/metro-owner-advisories'
    API = AdvisoryReview::API
    ProviderInterrupted = Class.new(Failure)

    attr_reader :binding

    def initialize(root, metro, attribution, kotlin, refresh, classpaths, embedded)
      @root = root
      @ownership = AssessmentMetroEmbeddedReplay.new(root, metro, attribution, kotlin, refresh, classpaths)
      @embedded = @ownership.retained_phases(embedded)
      @binding = @ownership.binding.merge('embedded_checkpoint_sha256' => Maintenance.file_sha(embedded))
      owner = File.expand_path('../../../..', metro)
      report, path, seal = AssessmentPacket.read(owner, metro)
      raise Failure, 'Metro owner advisory source changed' unless seal == @binding.fetch('parent_packet_sha256')

      @directory = File.dirname(path)
      @metro_evidence = report.fetch('provider_evidence')
      row = BOOTSTRAP.metro_pair!(report)
      @original = PHASES.to_h do |phase|
        [phase, AssessmentMetroSecurityReplay.phase_receipts(@directory, row, @binding.fetch('native_run_id'), phase).first]
      end
      policy = read_json(File.join(owner, 'maintenance-policy.json'))
      @max_age = policy.fetch('advisory_max_age_hours') * 3600
      @refresh = read_json(refresh)
      @refresh_directory = File.dirname(File.expand_path(refresh))
      @refresh_ledger_path = File.join(@refresh_directory, REFRESH::LEDGER)
      @refresh_ledger_sha = Maintenance.file_sha(@refresh_ledger_path)
      @refresh_ledger = REFRESH.checked_ledger(@refresh_ledger_path, @refresh.fetch('binding'))
    end

    def run
      id = @binding.fetch('run_id')
      store = RunStore.new(File.join(@root, STORE))
      store.lock(id) do
        directory = store.path(id)
        Dir.mkdir(directory, 0o700) unless File.exist?(directory)
        raise Failure, 'Metro owner advisory run directory changed' unless File.realpath(directory) == directory

        phases, shared = verified_plan
        plan = { 'binding' => @binding, 'phases' => phases, 'retained_shared_queries' => shared }
        plan_file = File.join(directory, 'plan.json')
        resumed = File.exist?(plan_file)
        if resumed
          raise Failure, 'Metro owner advisory query checkpoint changed' unless read_json(plan_file) == plan
        else
          RunStore.atomic(plan_file, plan)
        end
        ledger_path = File.join(directory, REFRESH::LEDGER)
        seed_ledger(directory, ledger_path) unless File.exist?(ledger_path)
        output = File.join(directory, 'report.json')
        previous = read_json(output) if File.exist?(output)
        as_of = previous ? Time.iso8601(previous.fetch('checked_at')) : Time.now.utc
        completed = Time.iso8601(previous.fetch('completed_at')) if previous
        if completed && !completed.between?(as_of, Time.now.utc)
          raise Failure, 'Metro owner advisory completion time changed'
        end
        ledger = checked_continuation(ledger_path)
        result = resolve_queries(phases, shared, directory, ledger_path, as_of, verify_at: completed)
        completed ||= Time.now.utc
        ledger = checked_continuation(ledger_path)
        if ledger.fetch('requests') > @refresh_ledger.fetch('requests') && completed > Time.iso8601(ledger.fetch('deadline_at'))
          raise Failure, 'Metro owner advisory continuation exceeded the original provider window'
        end
        packet = result.merge('schema' => 1, 'state' => 'metro_owner_advisories_verified', 'binding' => @binding,
          'plan_sha256' => Maintenance.digest(plan), 'checked_at' => as_of.iso8601(6), 'completed_at' => completed.iso8601(6), 'adoption_authorized' => false,
          'budget' => ledger.slice('requests', 'request_limit', 'charged_bytes', 'byte_limit', 'deadline_at', 'sha256'))
        packet['packet_sha256'] = Maintenance.digest(packet)
        AssessmentPacket.reference!(@refresh_ledger_path, @refresh_ledger_sha)
        if previous
          raise Failure, 'Metro owner advisory packet changed' unless previous == packet
        else
          RunStore.atomic(output, packet)
        end
        packet.merge('file' => output, 'reused_query_checkpoint' => resumed)
      end
    rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError
      raise Failure, 'Metro owner advisory evidence or checkpoint is missing or malformed'
    end

    def verified_plan
      shared = {}
      ownership = {}
      phases = PHASES.to_h do |phase|
        owners = nil
        inputs = nil
        closure = @ownership.verify_phase(phase) do |current, libraries, compile, runtime, plugins|
          inputs = current
          owners = { 'verified_compiler_library' => libraries.fetch('bindings').filter_map { |row| row.dig('lead', 'component') if row['verified'] },
            'verified_swift_exporter_compile_library' => matched_components(compile),
            'verified_swift_exporter_runtime_library' => matched_components(runtime),
            'verified_compiler_plugin_publication' => plugins.fetch('references').map { |ref| ref.fetch('component') } }
        end
        unless closure == @embedded.fetch(phase) && closure.values_at('state', 'remaining_provenance_gaps') == ['complete', []]
          raise Failure, 'Metro embedded ownership receipt changed before advisory verification'
        end
        claims = closure.dig('comparison', 'archives').flat_map { |archive| archive.fetch('claims') }
        owners.merge!('verified_embedded_member' => claims.map { |claim| claim.fetch('component') },
          'verified_embedded_publisher_overlay' => claims.filter_map { |claim| claim.dig('relocation', 'alternate_component') },
          'verified_embedded_container' => closure.fetch('resolved_conflicts').map { |conflict| conflict.fetch('outer_component') })
        raw = inputs.fetch('queries')
        original = @original.fetch(phase).fetch('queries')
        raise Failure, 'Regenerated Metro query plan lost captured queries' unless (original - raw).empty?

        shared[phase] = raw - original
        archives = @refresh.fetch('selected_archives').fetch(phase)
        unless archives['state'] == 'complete' && archives['verified'] == archives['selected'] &&
               archives['selected'].positive? && archives['unverified_paths'].empty?
          raise Failure, "Metro selected archive coverage is incomplete for #{phase}"
        end
        ownership[phase] = { 'selected_archives' => archives,
          'classpath' => @ownership.prior_classpaths.fetch(phase).slice('explicit_paths', 'verified_explicit_paths', 'implicit_inputs_matched',
            'jvm_spans', 'native_spans', 'phase_proof_sha256'),
          'embedded' => closure.slice('containers_verified', 'claims_verified', 'verified_class_matches', 'resolved_conflicts')
            .merge('proof_sha256' => Maintenance.digest(closure)),
          'gaps' => [] }
        [phase, merge_owners(inputs, owners)]
      end
      additions = shared.fetch('baseline')
      unless additions == shared.fetch('candidate') && Maintenance.digest(additions) == @refresh.dig('binding', 'additional_queries_sha256')
        raise Failure, 'Retained Metro shared advisory plan changed'
      end
      [phases, additions, ownership]
    end

    def matched_components(proof)
      proof.fetch('bindings').filter_map { |row| row['component'] if row['state'] == 'matched' }
    end

    def merge_owners(inputs, owners)
      self.class.merge_owners(inputs, owners)
    end

    def self.merge_owners(inputs, owners)
      queries = inputs.fetch('queries').dup
      origins = inputs.fetch('origins').transform_values(&:dup)
      owner_queries = []
      owners.each do |authority, components|
        components.uniq.each do |component|
          query = AssessmentCompilerLibraries.query(component)
          queries << query
          owner_queries << query
          entry = (origins[Maintenance.digest(query)] ||= [])
          entry.delete('compiler_library_publication_lead_unverified') if authority == 'verified_compiler_library'
          entry.delete('possible_embedded_publisher_overlay') if authority == 'verified_embedded_publisher_overlay'
          entry << authority
        end
      end
      queries = queries.uniq.sort_by { |query| JSON.generate(query) }
      { 'queries' => queries, 'origins' => origins.sort.to_h.transform_values { |value| value.uniq.sort },
        'verified_owner_query_count' => owner_queries.uniq.size }
    end

    def retained_responses(shared)
      captured = Time.iso8601(@refresh.fetch('completed_at'))
      original = AssessmentAdvisoryReplay::RetainedAdvisories.new(File.join(@directory, 'evidence'), @metro_evidence,
        @original, capture_end: captured, max_age: @max_age)
      retained = AssessmentSecurity.collect_advisories(original, @original.transform_values { |phase| phase.slice('queries', 'origins') }, now: captured)
      fields = %w[queries_sha256 batches records findings]
      unless retained.all? { |phase, receipt| receipt['advisory_state'] == 'complete' && receipt.values_at(*fields) == @original.fetch(phase).values_at(*fields) }
        raise Failure, 'Retained Metro advisory responses differ from their sealed capture'
      end

      publisher = REFRESH::Reader.new(@refresh_directory, @refresh_ledger.fetch('receipts'))
      origins = shared.to_h { |query| [Maintenance.digest(query), ['independently_reviewed_bootstrap_member']] }
      added = AssessmentSecurity.collect_advisories(publisher, { 'shared' => { 'queries' => shared, 'origins' => origins } }, now: captured).fetch('shared')
      unless added['advisory_state'] == 'complete' && Maintenance.digest(added.except('created_at')) == @refresh.dig('shared_refresh', 'receipt_sha256')
        raise Failure, 'Retained shared Metro advisory responses changed'
      end
      retained.values + [added]
    end

    def resolve_queries(phases, shared, directory, ledger_path, as_of, verify_at:)
      resolve(phases, shared, as_of, now: verify_at) { continuation_reader(directory, ledger_path, verify_at) }
    end

    def resolve(phases, shared, as_of, now: nil, recheck: [], include_phase_results: false)
      self.class.resolve_from_retained(phases, retained_responses(shared), as_of: as_of, max_age: @max_age,
        now: now, recheck: recheck, include_phase_results: include_phase_results) { yield }
    end

    def self.resolve_from_retained(phases, retained, as_of:, max_age:, now: nil, recheck: [], include_phase_results: false)
      index = EvidenceIndex.new(as_of, max_age)
      retained.each { |receipt| index.add(receipt) }
      union = phases.values.flat_map { |phase| phase.fetch('queries') }.uniq.sort_by { |query| JSON.generate(query) }
      raise Failure, 'Metro recheck must target an exact selected advisory query' unless (recheck - union).empty?

      missing = union.reject { |query| index.fresh_query?(query) }
      stale = missing.count { |query| index.recorded_query?(query) }
      revalidated = recheck - missing
      reader = nil
      unless missing.empty? && revalidated.empty?
        reader = yield
        inputs = { 'queries' => missing + revalidated, 'origins' => {} }
        responses, = AssessmentSecurity.query_receipt(reader, inputs, now: now)
        require_responses!(responses.fetch('reasons'), 'New or stale Metro query coverage incomplete')

        index.add(responses)
      end
      ids = union.flat_map { |query| index.query_matches(query) }.uniq.sort
      fetches = ids.reject { |id| index.fresh_finding?(id) }
      unless fetches.empty?
        reader ||= yield
        fetches.each do |id|
          row = AssessmentSecurity.finding_record(reader, id, now: now)
          require_responses!(row.fetch('errors'), 'New or stale Metro advisory record incomplete')

          index.add_finding(row.fetch('packet'))
        end
      end
      scope = phases.transform_values do |phase|
        queries = phase.fetch('queries')
        hits = queries.each_with_object({}) do |query, map|
          index.query_matches(query).each { |id| (map[id] ||= []) << query }
        end
        findings = hits.sort.map { |id, matched| index.finding(id).merge('queries' => matched) }
        { 'queries' => queries, 'queries_sha256' => Maintenance.digest(queries), 'findings' => findings,
          'advisory_state' => 'complete', 'state' => 'provider_complete' }
      end
      comparison = AssessmentSecurity.advisory_query_comparison(scope)
      raise Failure, 'Regenerated Metro advisory comparison incomplete' unless comparison['state'] == 'complete'

      summary = phases.to_h do |phase, plan|
        evidence = scope.fetch(phase)
        [phase, { 'queries' => evidence.fetch('queries').size, 'findings' => evidence.fetch('findings').size,
          'verified_owner_queries' => plan.fetch('verified_owner_query_count'), 'origins_sha256' => Maintenance.digest(plan.fetch('origins')) }]
      end
      result = { 'phases' => summary, 'query_comparison' => comparison, 'finding_delta' => AssessmentSecurity.finding_delta(scope),
        'refresh' => { 'retained_queries' => union.size - missing.size - revalidated.size, 'new_queries' => missing.size - stale,
          'stale_queries' => stale, 'refreshed_finding_records' => fetches.size } }
      if include_phase_results
        result['advisories'] = scope
        result['refresh']['revalidated_queries'] = revalidated.size
      end
      result
    end

    def self.require_responses!(errors, message)
      return if errors.empty?
      raise ProviderInterrupted, errors.join(', ') if errors.all? { |reason| reason.match?(AssessmentSwiftProvider::RETRYABLE) }

      raise Failure, message
    end

    class EvidenceIndex
      def initialize(as_of, max_age)
        @as_of, @max_age = as_of, max_age
        @queries, @records = {}, {}
      end

      def add(receipt)
        receipt.fetch('batches').each do |packet|
          queries = packet.dig('request', 'queries')
          rows = JSON.parse(packet.fetch('body')).fetch('results')
          raise Failure, 'Metro retained advisory batch positions changed' unless queries.size == rows.size

          stamp = Time.iso8601(packet.fetch('retrieved_at'))
          queries.zip(rows).each do |query, result|
            hits = result.fetch('vulns', []).map { |row| row.fetch('id') }.uniq.sort
            previous = @queries[query]
            if previous && fresh?(previous) && fresh?([stamp]) && previous.last != hits
              raise Failure, 'Fresh Metro advisory responses disagree for a shared query'
            end
            @queries[query] = [stamp, hits] unless previous && previous.first > stamp
          end
        end
        receipt.fetch('records').each { |packet| add_finding(packet) }
      end

      def add_finding(packet)
        time = Time.iso8601(packet.fetch('retrieved_at'))
        document = JSON.parse(packet.fetch('body'))
        id = document.fetch('id')
        @records[id] = [time, packet] unless @records.key?(id) && @records[id].first > time
      end

      def recorded_query?(query) = @queries.key?(query)
      def fresh_query?(query) = fresh?(@queries[query])
      def fresh_finding?(id) = fresh?(@records[id])
      def query_matches(query) = @queries.fetch(query).last

      def finding(id)
        stamp, packet = @records.fetch(id)
        reader = Object.new
        reader.define_singleton_method(:packet) { |*, **| packet }
        AssessmentSecurity.finding_record(reader, id, now: [@as_of, stamp].max).fetch('finding')
      end

      def fresh?(entry)
        entry && (@as_of - entry.first).between?(0, @max_age)
      end
    end

    def seed_ledger(directory, path)
      @refresh_ledger.fetch('receipts').map { |receipt| receipt.fetch('sha256') }.uniq.each do |sha|
        name = sha + '.body'
        original = File.join(@refresh_directory, name)
        target = File.join(directory, name)
        AssessmentPacket.reference!(original, sha)
        FileUtils.cp(original, target) unless File.exist?(target) || File.symlink?(target)
        AssessmentPacket.reference!(target, sha)
      end
      RunStore.atomic(path, @refresh_ledger)
    end

    def checked_continuation(path)
      ledger = REFRESH.checked_ledger(path, @refresh_ledger.fetch('binding'))
      %w[receipts failures].each do |key|
        original = @refresh_ledger.fetch(key)
        unless ledger.fetch(key).take(original.size) == original && ledger.fetch(key).drop(original.size).all? { |receipt| receipt.fetch('url').start_with?(API) }
          raise Failure, 'Metro advisory continuation changed the original ledger receipts'
        end
      end
      unless ledger.values_at('deadline_at', 'request_limit', 'byte_limit') == @refresh_ledger.values_at('deadline_at', 'request_limit', 'byte_limit') &&
             ledger.fetch('requests') >= @refresh_ledger.fetch('requests') && ledger.fetch('charged_bytes') >= @refresh_ledger.fetch('charged_bytes')
        raise Failure, 'Metro advisory continuation reset the provider budget'
      end
      ledger
    end

    def continuation_reader(directory, path, verify_only)
      if verify_only
        REFRESH::Reader.new(directory, checked_continuation(path).fetch('receipts'))
      else
        AssessmentHTTP.new(directory, max_requests: REFRESH::REQUESTS, max_total_bytes: REFRESH::BYTES,
          checkpoint: path, checkpoint_binding: @refresh_ledger.fetch('binding'), resume: true, advisory_max_age: @max_age)
      end
    end

    def read_json(path)
      path = File.expand_path(path)
      AssessmentBootstrapOwnership.read_json(path, 8 * 1024 * 1024, Maintenance.file_sha(path))
    end
  end
end
