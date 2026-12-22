# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Keeps the quality of a photograph that Discourse halves because it is over
  # the forum's upload limit (`max_image_size_kb`).
  #
  # The halved file replaces the upload for good. Discourse asks libvips for it
  # without a JPEG quality (UploadCreator#downsize!), so it is saved at
  # libvips' default: quality 75, with a quarter of the colour detail. This has
  # been so since Discourse commit 80c2c3fe7 (October 2026). ImageMagick, used
  # before that, kept the quality of the member's file.
  #
  # From quality 90 up, libvips also keeps the full colour detail (4:4:4).
  #
  # The halving is the only caller that passes both this operation and `scale`.
  # Every other image goes straight through: smaller copies, avatars, profile
  # backgrounds, PNG and WebP.
  #
  # If anything here fails, Discourse's own call runs, as if this file did not
  # exist. The spec tells us when Discourse changes this step, and when it sets
  # a quality itself. Then delete this file, its spec and its line in plugin.rb.
  module HalvedPhotographExtension
    # Best first. A halved photograph that is still over the limit would be
    # halved again, or refused, so a lower quality is tried before that, and
    # then Discourse's own.
    QUALITIES = [95, 90].freeze

    def thumbnail(*args, **options, &block)
      if npn_halved_photograph?(options)
        saved =
          npn_save_under_limit(options) { |quality| super(*args, **options, quality:, &block) }
        return if saved
      end

      super
    end

    private

    def npn_halved_photograph?(options)
      SiteSetting.npn_submissions_enabled && options[:operation] == :optimized_image_downsize &&
        options[:scale].present? && options[:quality].nil? &&
        %w[jpg jpeg].include?(options[:output_format].to_s.downcase) &&
        options[:input_path] != options[:output_path]
    end

    def npn_save_under_limit(options)
      QUALITIES.any? do |quality|
        yield quality
        File.size(options[:output_path]) < SiteSetting.max_image_size_kb.kilobytes
      end
    rescue StandardError => error
      Discourse.warn_exception(
        error,
        message: "NPN: could not set the quality of a halved photograph",
      )
      false
    end
  end
end
