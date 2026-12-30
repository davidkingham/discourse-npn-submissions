# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Refuses HEIC photographs, the kind an iPhone saves, and asks for a JPG.
  #
  # Discourse keeps a HEIC file as it is and makes no smaller copies of it, and
  # most browsers can't draw one, so the photograph posts as an empty frame. The
  # forms say so before the file is sent (see npn-photo-kind.js). This check
  # covers every other way in, such as the reply box.
  #
  # It goes by the file itself and not its name, since a phone may turn a
  # photograph into a JPG on the way and leave the old name on it.
  module HeicUploadExtension
    HEIC_BRANDS = %w[heic heix heim heis hevc hevx].freeze

    def create_for(user_id)
      if npn_heic?
        @upload.errors.add(:base, I18n.t("npn_submissions.errors.heic_not_shown"))
        return @upload
      end

      super
    end

    private

    # A HEIC file opens with a list of the formats it follows: four bytes of
    # length, "ftyp", then four letters for each format.
    def npn_heic?
      return false if !SiteSetting.npn_submissions_enabled
      return false if @opts[:external_upload_too_big]
      return false if !@file.respond_to?(:path) || @file.path.blank?

      head = File.binread(@file.path, 64).to_s
      return false if head[4, 4] != "ftyp"

      brands = head[8...head.unpack1("N")].to_s.scan(/.{4}/mn)
      brands.intersect?(HEIC_BRANDS)
    rescue SystemCallError
      false
    end
  end
end
