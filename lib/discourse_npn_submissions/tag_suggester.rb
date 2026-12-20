# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Suggests descriptive tags for a submitted photograph by sending it to the
  # NPN tag suggester: a small service that runs on the forum's own server
  # (see tagger/ in this repository), so photographs never go to an outside
  # company. Suggestions are limited to tags that already exist (the
  # descriptive tag group when one is set, else the forum's most-used tags).
  # The form only offers them; the member decides which to apply.
  module TagSuggester
    class Unavailable < StandardError
    end

    # Without a descriptive tag group, accept this many of the forum's
    # most-used tags.
    MAX_UNCONSTRAINED_CANDIDATES = 150

    OPEN_TIMEOUT = 2
    READ_TIMEOUT = 8

    module_function

    def enabled?
      SiteSetting.npn_submissions_ai_tag_suggestions_enabled
    end

    def available?
      enabled? && service_uri.present?
    end

    # The suggester's address, set by an admin. It is reached directly (it
    # lives on the private Docker network), so only plain http(s) is accepted.
    def service_uri
      raw = SiteSetting.npn_submissions_tag_suggester_url.to_s.strip
      return nil if raw.blank?

      uri = URI.parse(raw)
      return nil unless uri.is_a?(URI::HTTP) && uri.host.present?
      uri
    rescue URI::InvalidURIError
      nil
    end

    def max_suggestions
      SiteSetting.npn_submissions_ai_tag_suggestions_max.to_i.clamp(1, 10)
    end

    # Tags that may be suggested. Tags the server adds on its own (weekly
    # challenge, project) are left out, since the member never picks them.
    def candidate_tags
      names =
        if Policy.descriptive_tags_constrained?
          Policy.allowed_descriptive_tag_names
        else
          ::Tag
            .where("public_topic_count > 0")
            .order(public_topic_count: :desc)
            .limit(MAX_UNCONSTRAINED_CANDIDATES)
            .pluck(:name)
        end

      excluded =
        [
          SiteSetting.npn_submissions_weekly_challenge_tag,
          SiteSetting.npn_submissions_project_tag,
          SiteSetting.npn_submissions_project_fallback_tag,
        ].map { |name| name.to_s.strip.downcase }.reject(&:blank?)

      names.reject { |name| excluded.include?(name.downcase) }.sort
    end

    # Returns an array of existing tag names (possibly empty).
    def suggest(upload:)
      uri = service_uri
      raise Unavailable if uri.nil?

      candidates = candidate_tags
      return [] if candidates.empty?

      bytes = image_bytes(upload)
      raise Unavailable if bytes.blank?

      parse(request_tags(uri, bytes), candidates)
    end

    # The photograph's bytes. With S3 uploads the store downloads the file
    # into its local cache and hands back the cached path (older cores handed
    # back an open file), so both are accepted.
    def image_bytes(upload)
      store = Discourse.store
      source = store.external? ? store.download(upload) : store.path_for(upload)
      return nil if source.blank?

      if source.respond_to?(:read)
        begin
          source.binmode if source.respond_to?(:binmode)
          source.rewind if source.respond_to?(:rewind)
          source.read
        ensure
          source.close if source.respond_to?(:close)
        end
      elsif File.exist?(source.to_s)
        File.binread(source.to_s)
      end
    end

    def request_tags(uri, bytes)
      endpoint = uri.dup
      endpoint.path = "#{uri.path.to_s.chomp("/")}/suggest"

      http = Net::HTTP.new(endpoint.host, endpoint.port)
      http.use_ssl = endpoint.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT

      request = Net::HTTP::Post.new(endpoint.request_uri)
      request["Content-Type"] = "application/octet-stream"
      request.body = bytes

      response = http.request(request)
      raise Unavailable, "tag suggester answered #{response.code}" if response.code.to_i != 200

      JSON.parse(response.body)["tags"]
    rescue JSON::ParserError, SocketError, SystemCallError, Timeout::Error, IOError => e
      raise Unavailable, e.message
    end

    # Keeps only allowed tags, in the suggester's order, matched
    # case-insensitively and returned with the tag's real spelling.
    def parse(names, candidates)
      by_lowercase = candidates.index_by(&:downcase)
      Array(names)
        .filter_map { |name| by_lowercase[name.to_s.strip.downcase] }
        .uniq
        .first(max_suggestions)
    end
  end
end
