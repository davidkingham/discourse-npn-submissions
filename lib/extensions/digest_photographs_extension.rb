# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Shows the photograph of each popular topic large in the summary email, where
  # Discourse shows it 64 pixels high. Only the template for one popular topic is
  # replaced, so the rest of the email follows Discourse.
  module DigestPhotographsExtension
    VIEWS = File.expand_path("../../app/views_for_digest", __dir__)

    # Discourse's column is 650 pixels wide, with 16 pixels free on each side.
    MAX_WIDTH = 618
    MAX_HEIGHT = 600

    # The width at which the whole photograph fits. It is given in pixels because
    # not every mail program knows max-height. Nil when the size isn't known.
    def self.width_for(upload)
      width, height = upload&.width.to_i, upload&.height.to_i
      return if width <= 0 || height <= 0

      [width, MAX_WIDTH, (MAX_HEIGHT * width).fdiv(height).round].min.clamp(1..)
    end

    def digest(...)
      if SiteSetting.npn_submissions_enabled && SiteSetting.npn_submissions_large_digest_photographs
        prepend_view_path(VIEWS)
      end
      super
    end
  end
end
