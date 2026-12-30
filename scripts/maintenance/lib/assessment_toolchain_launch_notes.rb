# frozen_string_literal: true

require_relative 'assessment_toolchain_notes'

module Maintenance
  # Find early Amper articles through publisher links and the five tagged
  # documentation trees. This lane deliberately avoids the old WordPress API.
  module AssessmentToolchainLaunchNotes
    NOTES = AssessmentToolchainNotes
    API = NOTES::API
    HOST = NOTES::HOST
    CONTROL = 'https://blog.jetbrains.com/amper/2024/02/amper-update-february-2024/'
    LAUNCH = 'https://blog.jetbrains.com/amper/2023/11/amper-improving-the-build-tooling-user-experience/'
    DECEMBER = 'https://blog.jetbrains.com/amper/2023/12/amper-update-december-2023/'
    LAUNCH_ARTICLE = %r{\A/blog/2023/11/(?:0[1-9]|[12][0-9]|30)/amper-[a-z0-9][a-z0-9-]{0,135}/\z}
    EARLY_TAGS = %w[v0.1.0 v0.1.1 v0.1.2 v0.1.3 v0.1.4].freeze
    INDEXES = %w[/amper-sitemap.xml /wp-sitemap-posts-amper-1.xml /amper/2023/11/ /amper/2023/12/].freeze
    EARLY_ARTICLE = %r{\A/(?:amper|kotlin)/(?:2023/(?:10|11|12)|2024/01)/[^/]+/\z}
    DOCUMENT = %r{\A(?:README\.md|docs/(?:README|Overview|GettingStarted|Usage|index)\.md)\z}i
    PRODUCT_RELEASE = /\b(?:announc(?:e|ing)|releas(?:e|ing|ed)|introduc(?:e|ing))\s+(?:the\s+)?(?:experimental\s+|preview\s+)?Amper\s+(?:version\s+)?v?(\d+\.\d+\.\d+)(?!(?:[\w+-]|\.\w))/i
    FIRST_VERSION = /\b(?:first|initial)(?:\s+experimental)?\s+release\s+of\s+Amper[,:() –]+(?:version\s+)?v?(\d+\.\d+\.\d+)(?!(?:[\w+-]|\.\w))/i
    LIMIT = 12
    module_function

    def request?(uri)
      uri.host == HOST && uri.query.nil? && (INDEXES.include?(uri.path) || uri.path.match?(LAUNCH_ARTICLE))
    end

    def announcement_link(post)
      leads = post.fetch('body').scan(/<a\b[^>]*\bhref=["']([^"']+)["'][^>]*>(.*?)<\/a>/im).filter_map do |href, label|
        next unless NOTES.text(label).match?(/introduced Amper|initial announcement|launch announcement/i)

        uri = URI(CGI.unescapeHTML(href))
        uri.to_s if uri.scheme == 'https' && !uri.userinfo && !uri.fragment && uri.port == 443 &&
          request?(uri) && uri.path.match?(LAUNCH_ARTICLE)
      rescue URI::InvalidURIError
        nil
      end.uniq
      leads.first if leads.one?
    end

    def collect(http, releases, trees, follow_announcement: false)
      observations = []
      posts = {}
      observations << capture_article(http, CONTROL, posts)
      control = releases.find { |release| release.fetch('tag') == 'v0.2.0' }
      calibration = posts[CONTROL] && control && NOTES.match_article(posts.fetch(CONTROL), control.fetch('tag'))
      if !calibration
        return { 'state' => 'incomplete', 'control' => 'failed', 'matches' => {}, 'observations' => observations,
          'gaps' => ['toolchain_launch_notes_positive_control_failed'] }
      end

      leads = [LAUNCH]
      INDEXES.each do |path|
        url = "https://#{HOST}#{path}"
        observations << NOTES.observe(url) do
          raw = http.get(url, max_bytes: NOTES::MAX_BYTES, json: false)
          found = links(raw)
          leads.concat(found)
          { 'response_sha256' => Digest::SHA256.hexdigest(raw), 'launch_era_links' => found }
        end
      end

      releases.select { |release| EARLY_TAGS.include?(release.fetch('tag')) }.each do |release|
        tag = release.fetch('tag')
        observations << NOTES.observe(API + '/git/ref/tags/' + tag) do
          result = tagged_links(http, release.fetch('source'), trees.fetch(tag))
          leads.concat(result.fetch('launch_era_links'))
          result
        end
      end

      leads = leads.uniq.sort
      if leads.size > LIMIT
        return { 'state' => 'incomplete', 'control' => bind(calibration, control), 'matches' => {}, 'observations' => observations,
          'gaps' => ['toolchain_launch_notes_article_limit'] }
      end
      leads.each { |url| observations << capture_article(http, url, posts) }
      if follow_announcement && posts[DECEMBER] && (url = announcement_link(posts.fetch(DECEMBER)))
        observations << capture_article(http, url, posts).merge('linked_from' => DECEMBER)
      end
      matches = releases.to_h do |release|
        tag = release.fetch('tag')
        next [tag, bind(calibration, control)] if tag == 'v0.2.0'

        candidates = posts.except(CONTROL).values.filter_map { |post| match_article(post, tag) }
        result = if candidates.one?
          bind(candidates.first, release)
        else
          { 'state' => candidates.empty? ? 'unmatched' : 'ambiguous', 'authorities' => candidates }
        end
        [tag, result]
      end

      { 'state' => matches.values.all? { |row| row['state'] == 'matched' } ? 'complete' : 'incomplete',
        'search_window' => %w[2023-10-01 2024-01-31], 'control' => bind(calibration, control),
        'observations' => observations, 'matches' => matches, 'gaps' => [] }
    end

    def capture_article(http, url, posts)
      NOTES.observe(url) do
        posts[url] = NOTES.read_article(http, url)
        posts[url].except('body')
      end
    end

    def tagged_links(http, source, tree)
      paths = tree.keys.grep(DOCUMENT).sort
      raise Failure, 'toolchain_launch_notes_document_limit' if paths.size > 6

      charge = [0]
      docs = paths.map do |path|
        mode, sha = tree.fetch(path)
        raise Failure, 'toolchain_launch_notes_document_blob_required' unless mode == '100644'

        AssessmentAuthorityDocuments.document(http, source.fetch('commit'), path, charge, expected_blob: sha, api: API)
      end
      { 'tag' => source.fetch('tag'), 'commit' => source.fetch('commit'), 'documents' => docs.map { |doc| doc.except('body') },
        'launch_era_links' => docs.flat_map { |doc| links(doc.fetch('body')) }.uniq.sort }
    end

    def links(raw)
      text = raw.dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'toolchain_launch_notes_link_encoding' unless text.valid_encoding?

      # Only accept URLs as complete link values. A foreign URL with a
      # matching path or a search return URL supplies no discovery lead.
      hrefs = text.scan(/(?:href\s*=\s*["']|<loc>)([^<>"'\s]+)/i).flatten
      markdown = text.scan(/\((https:[^()\s]+)\)/).flatten
      (hrefs + markdown).filter_map do |value|
        value = CGI.unescapeHTML(value)
        url = value.start_with?('/') && !value.start_with?('//') ? "https://#{HOST}#{value}" : value
        next unless NOTES.article_url?(url)

        path = URI(url).path
        url if path.match?(EARLY_ARTICLE) && (path.start_with?('/amper/') || path.include?('amper'))
      end.uniq.sort
    end

    def match_article(post, tag)
      return unless post.fetch('title').match?(NOTES::PRODUCT)

      prose = post.fetch('body').gsub(/<(?:pre|code|script|style)\b[^>]*>.*?<\/(?:pre|code|script|style)>/im, ' ')
      introduction = prose.scan(/<p\b[^>]*>(.*?)<\/p>/im).take(4).flatten.map { |paragraph| NOTES.text(paragraph) }.join(' ')
      declarations = [PRODUCT_RELEASE, FIRST_VERSION, NOTES::RELEASE_INTRO].flat_map { |pattern| introduction.scan(pattern).flatten }.uniq
      return if declarations.size > 1

      match = NOTES.match_article(post, tag)
      return match if match
      return unless declarations == [tag.delete_prefix('v')]

      post.except('body').merge('notes_sha256' => Digest::SHA256.hexdigest(NOTES.text(prose)),
        'kind' => 'jetbrains_article', 'match_method' => 'launch_release_declaration')
    end

    def bind(authority, release)
      { 'state' => 'matched', 'authority' => authority, 'release_id' => release.dig('publication', 'release_id'),
        'tag_commit' => release.dig('source', 'commit') }
    end
  end
end
