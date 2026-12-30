# frozen_string_literal: true

require_relative 'assessment_toolchain_history'
require 'cgi'

module Maintenance
  # The historical publisher search reads period-specific JetBrains archives
  # and two exact upstream source snapshots. Only an explicit release heading
  # with substantive text can supply missing notes.
  module AssessmentToolchainNotes
    HOST = 'blog.jetbrains.com'
    API = AssessmentToolchainPublications::API
    FROM = '2023-10-01'
    THROUGH = '2024-05-31'
    MONTHS = %r{(?:2023/(?:10|11|12)|2024/0[1-5])}
    ARTICLE = %r{\A/(?:amper|kotlin)/#{MONTHS.source}/[a-z0-9][a-z0-9-]{0,150}/\z}
    ARCHIVE = %r{\A/(?:amper|kotlin)/wp-json/wp/v2/posts\z}
    QUERY = URI.encode_www_form('search' => 'Amper', 'after' => FROM + 'T00:00:00', 'before' => THROUGH + 'T23:59:59',
      'per_page' => '20', '_fields' => 'id,date_gmt,link,title,content').freeze
    LINKS = %w[
      https://blog.jetbrains.com/kotlin/2023/11/amper-improving-the-build-tooling-user-experience/
      https://blog.jetbrains.com/amper/2024/02/amper-update-february-2024/
      https://blog.jetbrains.com/amper/2024/05/amper-update-may-2024/
    ].freeze
    SNAPSHOTS = {
      'v0.2.2' => '22d72caf6fd0d26f73e58d7c00e7ab0817361d7d',
      'v0.3.0' => '3f902a1040c6fe4fd4bfe289c17631b4bc2acd53'
    }.freeze
    DOCUMENT = %r{\A(?:README\.md|docs/README\.md|(?:docs/)?(?:changelog|release[-_ ]notes|whats[-_ ]new)(?:\.(?:md|rst|txt)|/[a-zA-Z0-9._-]+\.md))\z}i
    PRODUCT = /\b(?:Amper|Kotlin Toolchain)\b/i
    WORD = /\p{L}{2,}/
    MAX_POSTS = 20
    MAX_URLS = 16
    MAX_BYTES = 2 * 1024 * 1024
    PARSER_REVISION = 2
    PUBLISHER_SECTION = %r{<section\b[^>]*\bclass=["'][^"']*\barticle-section\b[^"']*["'][^>]*>(.*?)</section>}im
    PUBLISHER_CONTENT = %r{<div\b[^>]*\bclass=["'][^"']*\bjs-toc-content\b[^"']*["'][^>]*>(.*)}im
    RELEASE_INTRO = /\b(?:with|in|for)\s+(?:the\s+)?v?(\d+\.\d+\.\d+)\s+release\b/i
    module_function

    def request?(uri)
      return false unless uri.host == HOST

      (uri.query.nil? && uri.path.match?(ARTICLE)) || (uri.query == QUERY && uri.path.match?(ARCHIVE))
    end

    def article_url?(url)
      uri = URI(url)
      uri.scheme == 'https' && !uri.userinfo && !uri.fragment && uri.port == 443 &&
        uri.query.nil? && request?(uri)
    rescue URI::InvalidURIError, ArgumentError
      false
    end

    def collect(http, releases, parser: PARSER_REVISION)
      search = []
      posts = {}
      %w[amper kotlin].each do |site|
        url = "https://#{HOST}/#{site}/wp-json/wp/v2/posts?#{QUERY}"
        search << observe(url) { archive(http, url, posts) }
      end
      documents = []
      SNAPSHOTS.each do |tag, commit|
        search << observe("#{API}/git/ref/tags/#{tag}") do
          snapshot(http, tag, commit, documents)
        end
      end

      leads = documents.flat_map { |doc| doc.fetch('body').scan(%r{https://blog\.jetbrains\.com/(?:amper|kotlin)/[^\s<>()"'\]]+}) }
      urls = (LINKS + posts.keys + leads.select { |url| article_url?(url) }).uniq.sort
      if urls.size > MAX_URLS
        return { 'state' => 'incomplete', 'observations' => search, 'matches' => {}, 'gaps' => ['toolchain_publisher_notes_url_limit'] }
      end
      (urls - posts.keys).each { |url| search << observe(url) { posts[url] = read_article(http, url, parser: parser); posts[url].except('body') } }
      matches = releases.to_h do |release|
        tag = release.fetch('tag')
        candidates = posts.values.filter_map { |post| match_article(post, tag, parser: parser) }
        candidates += documents.filter_map { |doc| match_document(doc, tag) }
        result = if candidates.one?
          { 'state' => 'matched', 'authority' => candidates.first, 'release_id' => release.dig('publication', 'release_id'),
            'tag_commit' => release.dig('source', 'commit') }
        else
          { 'state' => candidates.empty? ? 'unmatched' : 'ambiguous', 'authorities' => candidates }
        end
        [tag, result]
      end
      { 'state' => matches.values.all? { |row| row['state'] == 'matched' } ? 'complete' : 'incomplete',
        'search_window' => [FROM, THROUGH], 'observations' => search, 'matches' => matches, 'gaps' => [] }
    end

    def observe(url)
      { 'url' => url, 'state' => 'collected', 'evidence' => yield }
    rescue Failure => error
      raise if error.message.match?(AssessmentToolchainStableHistory::RETRYABLE)

      { 'url' => url, 'state' => 'unavailable', 'reason' => error.message }
    rescue KeyError, TypeError, ArgumentError, NoMethodError
      { 'url' => url, 'state' => 'unavailable', 'reason' => 'toolchain_publisher_notes_response_invalid' }
    end

    def archive(http, url, posts)
      raw = http.get(url, max_bytes: MAX_BYTES, json: false)
      rows = JSON.parse(raw)
      unless rows.is_a?(Array) && rows.size <= MAX_POSTS && rows.all? { |row| row.is_a?(Hash) }
        raise Failure, 'toolchain_publisher_notes_archive_invalid'
      end
      result = rows.map do |row|
        link = row.fetch('link')
        date = date_in_scope(row.fetch('date_gmt'))
        title = text(row.fetch('title').fetch('rendered'))
        body = row.fetch('content').fetch('rendered')
        unless article_url?(link) && date && title && body.is_a?(String)
          raise Failure, 'toolchain_publisher_notes_archive_entry_invalid'
        end
        { 'url' => link, 'published_at' => date, 'title' => title, 'body' => body,
          'response_sha256' => Digest::SHA256.hexdigest(raw), 'response_url' => url }
      end
      unless result.map { |post| post.fetch('url') }.uniq.size == result.size &&
             result.all? { |post| !posts.key?(post['url']) || post.values_at('title', 'body', 'published_at') == posts[post['url']].values_at('title', 'body', 'published_at') }
        raise Failure, 'toolchain_publisher_notes_archive_entry_ambiguous'
      end

      result.each { |post| posts[post.fetch('url')] ||= post }
      { 'response_sha256' => Digest::SHA256.hexdigest(raw), 'urls' => result.map { |post| post.fetch('url') },
        'at_page_limit' => rows.size == MAX_POSTS }
    rescue JSON::ParserError
      raise Failure, 'toolchain_publisher_notes_archive_invalid'
    end

    def snapshot(http, tag, expected, documents)
      source = AssessmentToolchainHistory.resolve_tag(http, tag, failure: 'toolchain_publisher_notes_history')
      raise Failure, 'toolchain_publisher_notes_history_tag_changed' unless source.fetch('commit') == expected

      commit = http.get(API + '/git/commits/' + expected, max_bytes: 128 * 1024)
      date = date_in_scope(commit.dig('committer', 'date'))
      raise Failure, 'toolchain_publisher_notes_history_date_invalid' unless date

      tree = AssessmentToolchainHistory.tree(http, source.fetch('tree'))
      paths = tree.keys.grep(DOCUMENT).sort
      raise Failure, 'toolchain_publisher_notes_document_limit' if paths.size > 12

      charge = [0]
      captured = paths.map do |name|
        mode, sha = tree.fetch(name)
        raise Failure, 'toolchain_publisher_notes_document_blob_required' unless mode == '100644'

        AssessmentAuthorityDocuments.document(http, expected, name, charge, expected_blob: sha, api: API).merge(
          'snapshot' => tag, 'source_commit_date' => date)
      end
      documents.concat(captured)
      source.merge('paths' => paths, 'source_commit_date' => date)
    end

    def read_article(http, url, parser: PARSER_REVISION)
      raw = http.get(url, max_bytes: MAX_BYTES, json: false)
      html = raw.dup.force_encoding(Encoding::UTF_8)
      raise Failure, 'toolchain_publisher_notes_article_encoding' unless html.valid_encoding?

      canonical = metadata(html, 'og:url')
      title = metadata(html, 'og:title')
      date = date_in_scope(metadata(html, 'article:published_time'))
      body = html[/<article\b[^>]*>(.*?)<\/article>/im, 1]
      body ||= html[PUBLISHER_SECTION, 1]&.[](PUBLISHER_CONTENT, 1) if parser >= PARSER_REVISION
      unless canonical == url && title && date && body
        raise Failure, 'toolchain_publisher_notes_article_identity_invalid'
      end

      { 'url' => url, 'published_at' => date, 'title' => text(title), 'body' => body,
        'response_url' => url, 'response_sha256' => Digest::SHA256.hexdigest(raw) }
    end

    def metadata(html, name)
      head = html.split(/<\/head>/i, 2).first
      values = head.to_s.scan(/<meta\b[^>]*>/i).filter_map do |meta|
        pairs = meta.scan(/([\w:-]+)\s*=\s*(["'])(.*?)\2/m).to_h { |key, _, value| [key.downcase, CGI.unescapeHTML(value)] }
        pairs['content'] if pairs['property'] == name || pairs['name'] == name
      end.uniq
      values.first if values.one?
    end

    def date_in_scope(date)
      return unless date.is_a?(String)

      time = Time.iso8601(date.match?(/\d{2}:\d{2}:\d{2}\z/) ? date + 'Z' : date)
      time.utc.iso8601 if time.utc.strftime('%F').between?(FROM, THROUGH)
    rescue ArgumentError
      nil
    end

    def exact_title?(title, tag)
      version = Regexp.escape(tag.delete_prefix('v'))
      title.match?(/#{PRODUCT.source}(?:\s*[:–-]?\s*(?:version\s+|update\s+|release\s+)?|\s+)v?#{version}(?![\w.+-])/i)
    end

    def match_article(post, tag, parser: PARSER_REVISION)
      return unless post.fetch('title').match?(PRODUCT)

      body = post.fetch('body').gsub(/<(?:script|style)\b[^>]*>.*?<\/(?:script|style)>/im, ' ')
      if exact_title?(post.fetch('title'), tag)
        notes = text(body)
        method = 'release_title'
      elsif parser >= PARSER_REVISION && release_introduction?(body, tag)
        notes = text(body)
        method = 'release_introduction'
      else
        version = Regexp.escape(tag.delete_prefix('v'))
        headings = body.to_enum(:scan, /<h([1-6])\b[^>]*>(.*?)<\/h\1>/im).map { Regexp.last_match }
        eligible = headings.select do |match|
          title = text(match[2])
          exact_title?(title, tag) || title.match?(/\Av?#{version}(?:\s*[:–]\s*[^\n]+)?\z/i)
        end
        return unless eligible.one?

        match = eligible.first
        following = headings.find { |heading| heading.begin(0) > match.begin(0) && heading[1].to_i <= match[1].to_i }
        notes = text(body[match.end(0)...(following ? following.begin(0) : body.length)])
        method = 'release_heading'
      end
      return unless notes.match?(WORD)

      result = post.except('body').merge('notes_sha256' => Digest::SHA256.hexdigest(notes), 'kind' => 'jetbrains_article')
      result['match_method'] = method if parser >= PARSER_REVISION
      result
    end

    def release_introduction?(body, tag)
      prose = body.gsub(/<(?:pre|code)\b[^>]*>.*?<\/(?:pre|code)>/im, ' ')
      paragraphs = prose.scan(/<p\b[^>]*>(.*?)<\/p>/im).take(4).flatten
      introduction = paragraphs.map { |paragraph| text(paragraph) }.join(' ')
      introduction.scan(RELEASE_INTRO).flatten.uniq == [tag.delete_prefix('v')]
    end

    def match_document(doc, tag)
      return if File.basename(doc.fetch('path')).downcase == 'readme.md'

      lines = doc.fetch('body').lines
      version = Regexp.escape(tag.delete_prefix('v'))
      headings = lines.each_index.select { |index| lines[index].match?(/\A\#{1,6}\s/) }
      matches = headings.select { |index| lines[index].match?(/\A\#{1,6}\s+\[?v?#{version}\]?(?:\s*[-–]\s*\d{4}-\d{2}-\d{2})?\s*\z/) }
      return unless matches.one?

      start = matches.first
      level = lines[start][/\A#+/].size
      finish = headings.find { |index| index > start && lines[index][/\A#+/].size <= level } || lines.size
      notes = lines[(start + 1)...finish].join
      return unless notes.match?(WORD)

      doc.except('body').merge('notes_sha256' => Digest::SHA256.hexdigest(notes), 'kind' => 'jetbrains_repository_notes')
    end

    def text(html)
      CGI.unescapeHTML(html.gsub(/<[^>]*>/m, ' ')).tr("\u00a0", ' ').gsub(/\s+/, ' ').strip
    end
  end
end
