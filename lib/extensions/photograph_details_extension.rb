# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Tidies the details saved in a file before Discourse keeps it. See
  # PhotographDetails for what goes and what stays.
  #
  # Every way in ends here: the forms, the reply box, the Critique Workspace,
  # avatars, replies by email, pictures copied from other sites, and uploads
  # that go straight to storage. It runs first, so the smaller copies are made
  # from the tidied file.
  #
  # Discourse's own `strip_image_metadata` can't do this job: it takes the
  # colour profile as well, and it never looks at WebP, HEIC, large PNG or raw
  # files.
  module PhotographDetailsExtension
    SCRIPT = File.expand_path("../../script/tidy_photograph_details.rb", __dir__)
    # A file of 95 MB takes less than a second and 400 MB, a photograph of 3 MB
    # next to nothing. A file that needs more than this is kept as it came.
    MAX_SECONDS = 5
    MAX_MEGABYTES = 450

    def create_for(user_id)
      npn_tidy_photograph_details
      super
    end

    private

    def npn_tidy_photograph_details
      return if !SiteSetting.npn_submissions_enabled
      return if !SiteSetting.npn_submissions_tidy_photograph_details
      return if @opts[:for_theme] || @opts[:for_site_setting] || @opts[:for_export]
      return if @opts[:external_upload_too_big]
      return if !@file.respond_to?(:path) || @file.path.blank?

      # A file of its own, because the one we were given may not be ours to
      # change. Discourse reads the type of a PNG from the ending.
      tidied = Tempfile.new(["photograph", File.extname(@file.path)], binmode: true)
      Discourse::Utils.execute_command(
        ENV.slice("PATH"),
        RbConfig.ruby,
        "--disable=gems",
        SCRIPT,
        @file.path,
        tidied.path,
        MAX_MEGABYTES.to_s,
        timeout: MAX_SECONDS,
        unsetenv_others: true,
      )
      return tidied.close! if tidied.size == 0

      @file.respond_to?(:close!) ? @file.close! : @file.close
      @file = tidied
    rescue StandardError => error
      tidied&.close!
      Discourse.warn_exception(error, message: "NPN: could not tidy the details of an upload")
    end
  end
end
