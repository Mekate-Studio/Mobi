# frozen_string_literal: true

require_relative 'assessment_swift_resolver'
require 'base64'

module Maintenance
  # The continuation can add the selected publisher tag and the minimum
  # Case Paths tag named by its manifest to task-owned offline mirrors.
  module AssessmentSwiftGit
    REPOSITORY = 'swift-composable-architecture'
    CASE_PATHS = 'swift-case-paths'
    MANIFEST_REQUIREMENT = %r{url:\s*"https://github\.com/pointfreeco/swift-case-paths",\s*from:\s*"([0-9]+\.[0-9]+\.[0-9]+)"}
    module_function

    def prepare(http, input_path, directory, selection, owner:)
      input = JSON.parse(DependencyPatch.input(input_path))
      mirrors = input.fetch('mirrors')
      owned = mirrors.values.all? do |path|
        File.realpath(path) == path && path.start_with?(owner + '/') && File.directory?(path) &&
          !File.exist?(File.join(path, 'objects/info/alternates'))
      end
      unless selection['identity'] == REPOSITORY && owned
        raise Failure, 'Live Swift acquisitions need independent task-owned package mirrors'
      end

      tca = tag(http, mirrors, directory, REPOSITORY, selection.fetch('version'), selection.fetch('revision'), 32 * 1024 * 1024)
      bytes = git(mirrors.fetch(REPOSITORY), 'show', "#{selection.fetch('revision')}:Package.swift")
      versions = bytes.scan(MANIFEST_REQUIREMENT).flatten.uniq
      raise Failure, 'The selected TCA manifest needs a single exact Case Paths lower bound' unless versions.one?

      version = versions.first
      revision = AssessmentCatalog.commit(http, "pointfreeco/#{CASE_PATHS}", version)
      case_paths = tag(http, mirrors, directory, CASE_PATHS, version, revision, 4 * 1024 * 1024)
      { 'selection' => selection, 'manifest_sha256' => Digest::SHA256.hexdigest(bytes), 'sources' => [tca, case_paths] }
    end

    def tag(http, mirrors, directory, name, version, revision, limit)
      unless version.match?(/\A[0-9]+\.[0-9]+\.[0-9]+\z/) && revision.match?(DependencyPatch::COMMIT)
        raise Failure, 'Unsafe Swift publisher tag or revision'
      end

      mirror = mirrors.fetch(name)
      ref = "refs/tags/#{version}"
      path = File.join(directory, "swift-git-#{name}.json")
      if File.exist?(path)
        recorded = JSON.parse(DependencyPatch.input(path))
        unless recorded.values_at('identity', 'version', 'revision') == [name, version, revision] &&
               git(mirror, 'rev-parse', '--verify', "#{ref}^{commit}").strip == revision
          raise Failure, 'Saved Swift Git acquisition changed'
        end
        return recorded
      end

      already_present = git(mirror, 'rev-parse', '--verify', "#{ref}^{commit}", optional: true)&.strip
      raise Failure, 'Local Swift publisher tag points at a different commit' if already_present && already_present != revision
      charge = nil
      unless already_present
        charge = http.swift_git_acquisition(name, limit) do |url, token, timeout|
          fetch(mirror, url, token, ref, limit, timeout)
        end
      end
      unless git(mirror, 'rev-parse', '--verify', "#{ref}^{commit}").strip == revision
        raise Failure, 'Swift mirror tag differs from the official revision'
      end
      proof = { 'identity' => name, 'version' => version, 'revision' => revision,
        'tree' => git(mirror, 'rev-parse', '--verify', "#{ref}^{tree}").strip, 'budget' => charge }
      RunStore.atomic(path, proof)
      proof
    end

    def verify!(report, directory, initial, ledger)
      proof = report.fetch('swift_git')
      input = JSON.parse(DependencyPatch.input(File.join(directory, AssessmentSwiftResolver::FILE)))
      mirrors = input.fetch('mirrors')
      selection = report.fetch('swift_resolution_candidate')
      sources = proof.fetch('sources')
      raise Failure, 'Expected one TCA tag and its Case Paths constraint' unless sources.size == 2

      tca, dependency = sources
      manifest = git(mirrors.fetch(REPOSITORY), 'show', "#{selection.fetch('revision')}:Package.swift")
      unless proof.fetch('selection') == selection && proof.fetch('manifest_sha256') == Digest::SHA256.hexdigest(manifest) &&
             tca.values_at('identity', 'version', 'revision') == [REPOSITORY, *selection.values_at('version', 'revision')] &&
             dependency.fetch('identity') == CASE_PATHS && manifest.scan(MANIFEST_REQUIREMENT).flatten.uniq == [dependency.fetch('version')]
        raise Failure, 'Continued Swift source inputs differ from the selected publisher manifest'
      end

      verify_case_paths_commit!(report, directory, dependency)
      sources.each do |source|
        name, version, revision, tree = source.values_at('identity', 'version', 'revision', 'tree')
        ref = "refs/tags/#{version}"
        path = File.join(directory, "swift-git-#{name}.json")
        unless JSON.parse(DependencyPatch.input(path)) == source &&
               git(mirrors.fetch(name), 'rev-parse', '--verify', "#{ref}^{commit}").strip == revision &&
               git(mirrors.fetch(name), 'rev-parse', '--verify', "#{ref}^{tree}").strip == tree
          raise Failure, 'Continued Swift mirror evidence changed'
        end
      end
      charges = sources.filter_map { |source| source['budget'] }
      slots = charges.flat_map { |charge| charge.fetch('request_slots') }
      unless slots.uniq == slots && slots.all? { |slot| slot.between?(initial.fetch('requests') + 1, ledger.fetch('requests')) } &&
             charges.sum { |charge| charge.fetch('charged_bytes') } <= ledger.fetch('charged_bytes') - initial.fetch('charged_bytes')
        raise Failure, 'Swift Git acquisitions exceed the continued ledger'
      end
    end

    def verify_case_paths_commit!(report, directory, dependency)
      version, revision = dependency.values_at('version', 'revision')
      url = "https://api.github.com/repos/pointfreeco/#{CASE_PATHS}/commits/#{CGI.escape('refs/tags/' + version)}"
      matching = report.fetch('provider_evidence').select do |receipt|
        receipt.values_at('url', 'transport', 'request_sha256') == [url, 'https', Maintenance.digest(nil)]
      end
      raise Failure, 'Expected one official Case Paths tag response' unless matching.one?

      sha = matching.first.fetch('sha256')
      path = File.join(directory, 'evidence', sha + '.body')
      AssessmentPacket.reference!(path, sha)
      body = JSON.parse(File.binread(path))
      unless body.values_at('sha', 'html_url') == [revision, "https://github.com/pointfreeco/#{CASE_PATHS}/commit/#{revision}"]
        raise Failure, 'Continued Case Paths revision differs from the official tag response'
      end
    end

    def fetch(mirror, url, token, ref, limit, timeout)
      raise Failure, 'Invalid assessment credential format' unless token.match?(/\A[!-~]+\z/)

      Dir.mktmpdir('mobi-swift-git-') do |owned|
        header = "Authorization: Basic #{Base64.strict_encode64('x-access-token:' + token)}"
        env = git_environment.merge('HOME' => owned, 'GIT_CONFIG_COUNT' => '1',
          'GIT_CONFIG_KEY_0' => 'http.extraHeader', 'GIT_CONFIG_VALUE_0' => header)
        # Protocol v2 uses discovery, reference lookup and one upload-pack request.
        argv = [File.realpath(RbConfig.ruby), '-e', 'Process.setrlimit(:FSIZE, Integer(ARGV.shift)); exec(*ARGV)',
          limit.to_s, '/usr/bin/git', '-C', mirror, '-c', 'protocol.version=2', '-c', 'http.followRedirects=false',
          '-c', 'credential.helper=', '-c', 'protocol.allow=never', '-c', 'protocol.https.allow=always',
          '-c', 'maintenance.auto=false', '-c', 'gc.auto=0', 'fetch', '--quiet', '--depth=1', '--no-tags',
          '--no-write-fetch-head', url, "#{ref}:#{ref}"]
        log = File.join(owned, 'fetch.log')
        status = Maintenance.run(argv, cwd: owned, env: env, log: log, timeout: timeout)
        unless status.success?
          diagnostic = File.binread(log, 4096).to_s.force_encoding(Encoding::UTF_8).scrub
          reason = case diagnostic
                   when /not find remote ref/ then 'tag not advertised'
                   when /authentication|[Ee]rror: 401|[Ee]rror: 403/ then 'authentication or access refused'
                   when /HTTP\/2|RPC failed|unexpected disconnect/i then 'remote transport interrupted'
                   when /size limit|index-pack failed/i then 'object pack unavailable within its limit'
                   else 'Git command failed'
                   end
          raise Failure, "Bounded official Swift Git fetch failed (#{reason})"
        end
      end
    end

    def git(mirror, *arguments, optional: false)
      out, _, status = Open3.capture3(git_environment, '/usr/bin/git', '-C', mirror, *arguments, unsetenv_others: true)
      return out if status.success?
      return if optional

      raise Failure, 'Swift mirror object unavailable'
    end

    def git_environment
      { 'PATH' => '/usr/bin:/bin', 'LC_ALL' => 'C', 'GIT_CONFIG_GLOBAL' => File::NULL,
        'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_NO_REPLACE_OBJECTS' => '1',
        'GIT_TERMINAL_PROMPT' => '0', 'GIT_ASKPASS' => '/usr/bin/false' }
    end
  end
end
