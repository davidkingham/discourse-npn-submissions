# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Hands one photograph from the NPN plugin for Lightroom to the submission form
  # that the member has open. See "Photographs from Lightroom" in the README.
  #
  # Lightroom isn't signed in. It makes up a code and opens the form with it. The
  # form, which is signed in, says here that it waits for that code, and only then
  # is a photograph taken. The form uploads it like any file the member chooses,
  # so nothing is done in the member's name by knowing the code alone.
  #
  # Kept in Redis, because it is needed for minutes only.
  module LightroomHandoff
    WAIT = 10.minutes
    MAX_BYTES = 8.megabytes
    MAX_TITLE = 255
    MAX_KEYWORDS = 2000
    JPEG_START = "\xFF\xD8\xFF".b

    module_function

    def allowed?(user)
      Policy.can_submit?(user) &&
        user.in_any_groups?(SiteSetting.npn_submissions_lightroom_groups_map)
    end

    # False when another member's form already has this code.
    def wait(user, code)
      fresh = { user_id: user.id, arrived: false }.to_json
      Discourse.redis.set(key(code), fresh, nx: true, ex: WAIT.to_i) ||
        find(code)&.dig(:user_id) == user.id
    end

    def open?(code)
      state = find(code)
      state.present? && !state[:arrived]
    end

    # What came for this member's form, or nil when it isn't theirs or is over.
    def for_user(user, code)
      state = find(code)
      state if state && state[:user_id] == user.id
    end

    # False when it isn't a JPEG of a sensible size, or no form waits for it.
    def deliver(code, file, title:, keywords:)
      return false if !open?(code) || file.size > MAX_BYTES
      photograph = File.binread(file.path)
      return false if !photograph.start_with?(JPEG_START)

      state =
        find(code).merge(
          arrived: true,
          title: title.to_s.strip.first(MAX_TITLE),
          keywords: keywords.to_s.first(MAX_KEYWORDS).split(",").map(&:strip).reject(&:blank?),
        )
      Discourse.redis.setex(file_key(code), WAIT.to_i, photograph)
      Discourse.redis.setex(key(code), WAIT.to_i, state.to_json)
      true
    end

    def photograph(code)
      Discourse.redis.get(file_key(code))&.b
    end

    def finish(code)
      Discourse.redis.del(key(code), file_key(code))
    end

    def find(code)
      state = Discourse.redis.get(key(code))
      JSON.parse(state, symbolize_names: true) if state
    end

    def key(code)
      "npn-lightroom:#{Digest::SHA256.hexdigest(code)}"
    end

    def file_key(code)
      "#{key(code)}:file"
    end
  end
end
