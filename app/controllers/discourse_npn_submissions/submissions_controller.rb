# frozen_string_literal: true

module DiscourseNpnSubmissions
  class SubmissionsController < ::ApplicationController
    requires_plugin DiscourseNpnSubmissions::PLUGIN_NAME

    before_action :ensure_logged_in,
                  only: %i[
                    create
                    outcome
                    preview
                    edit
                    update
                    update_raw_file
                    destroy_raw_file
                    daily_limit
                    descriptive_tags
                    weekly_challenge
                    suggest_tags
                  ]

    # GET /submit
    # Renders the Ember app; the client route decides which flow to open
    # based on the `type` query parameter.
    def new
      render html: nil, layout: true
    end

    # POST /npn-submissions/submissions
    def create
      raise Submitter::NotAllowed unless Policy.own_form?(current_user, params[:user_id])

      submission =
        Submitter.call(
          user: current_user,
          draft_id: params[:draft_id],
          form_key: params[:form_key],
          seen_at: params[:seen_at],
          attempt: params[:attempt],
          attrs: submission_params,
          tz_name: params[:client_timezone],
        )
      render_serialized(submission, SubmissionSerializer)
    rescue Submitter::NotAllowed
      render_json_error(I18n.t("npn_submissions.errors.not_allowed"), status: 403)
    rescue Submitter::InvalidType
      render_json_error(I18n.t("npn_submissions.errors.invalid_type"), status: 422)
    rescue Submitter::InvalidSubmission => e
      render_json_error(e.message, status: 422)
    rescue DailyLimit::Exceeded
      render_json_error(I18n.t("npn_submissions.errors.daily_limit_reached"), status: 422)
    rescue Submitter::CreationFailed => e
      render_json_error(e.message, status: 422)
    rescue Submitter::Withdrawn
      render_json_error(I18n.t("npn_submissions.errors.unexpected"), status: 409)
    rescue => e
      log_unexpected("create", e)
      render_json_error(I18n.t("npn_submissions.errors.unexpected"), status: 500)
    end

    # POST /npn-submissions/submissions/outcome
    # What became of a submission whose answer never reached the form: the
    # submission, or null when it wasn't posted. A POST, since after null that
    # attempt can't be posted any more (see Submitter.outcome).
    def outcome
      raise Discourse::InvalidAccess unless Policy.own_form?(current_user, params[:user_id])

      submission =
        Submitter.outcome(
          user: current_user,
          attempt: params.require(:attempt),
          draft_id: params[:draft_id],
          form_key: params[:form_key],
        )
      render json: {
               submission:
                 submission && serialize_data(submission, SubmissionSerializer, root: false),
             }
    end

    # GET /npn-submissions/submissions/:id/edit
    # The published submission plus what the form needs to open in edit mode:
    # whether images are locked (someone else has replied) and whether the post
    # was changed outside the form since it was last saved from it.
    def edit
      state = Editor.state(user: current_user, submission_id: params[:id])
      render json: {
               submission: serialize_data(state[:submission], SubmissionSerializer, root: false),
               images_locked: state[:images_locked],
               edited_outside_form: state[:edited_outside_form],
               image_limits: WeeklyChallengeInfo.image_limits_for_submission(state[:submission]),
             }
    rescue Editor::NotFound, Editor::NotEditable
      raise Discourse::NotFound
    rescue Editor::NotAllowed
      raise Discourse::InvalidAccess
    end

    # PUT /npn-submissions/submissions/:id
    # Saves the form back over the published post. `force` overwrites changes
    # made to the post outside the form (the client asks the user first).
    def update
      submission =
        Editor.call(
          user: current_user,
          submission_id: params[:id],
          attrs: submission_params,
          force: params[:force].to_s == "true",
        )
      render_serialized(submission, SubmissionSerializer)
    rescue Editor::NotFound, Editor::NotEditable
      raise Discourse::NotFound
    rescue Editor::NotAllowed
      render_json_error(I18n.t("npn_submissions.errors.edit_not_allowed"), status: 403)
    rescue Editor::ImagesLocked
      render_json_error(I18n.t("npn_submissions.errors.images_locked"), status: 422)
    rescue Editor::EditedOutsideForm
      render json: failed_json.merge(edited_outside_form: true), status: :conflict
    rescue Submitter::InvalidSubmission, Editor::Failed => e
      render_json_error(e.message, status: 422)
    rescue => e
      log_unexpected("update", e)
      render_json_error(I18n.t("npn_submissions.errors.unexpected"), status: 500)
    end

    # PUT /npn-submissions/submissions/:id/raw-file
    # Adds or changes the raw file of a published submission. The post stays as
    # it is.
    def update_raw_file
      submission =
        RawFile.save!(
          user: current_user,
          submission_id: params[:id],
          upload_id: params.require(:upload_id),
          note: params[:note],
          compare: params[:compare],
        )
      render json: { raw_file: RawFile.payload(submission) }
    rescue Editor::NotFound, Editor::NotEditable
      raise Discourse::NotFound
    rescue Editor::NotAllowed
      render_json_error(I18n.t("npn_submissions.errors.edit_not_allowed"), status: 403)
    rescue RawFile::Invalid => e
      render_json_error(e.message, status: 422)
    end

    # DELETE /npn-submissions/submissions/:id/raw-file
    def destroy_raw_file
      RawFile.remove!(user: current_user, submission_id: params[:id])
      head :no_content
    rescue Editor::NotFound, Editor::NotEditable
      raise Discourse::NotFound
    rescue Editor::NotAllowed
      render_json_error(I18n.t("npn_submissions.errors.edit_not_allowed"), status: 403)
    end

    # POST /npn-submissions/preview
    # Builds the post markdown/cooked HTML for the submitted form without saving a
    # draft, creating uploads or a topic, or counting against the daily limit.
    def preview
      result =
        Submitter.preview(
          user: current_user,
          attrs: submission_params,
          tz_name: params[:client_timezone],
        )
      render json: {
               markdown: result[:markdown],
               cooked: PrettyText.cook(result[:markdown]),
               tags: result[:tags],
             }
    rescue Submitter::NotAllowed
      render_json_error(I18n.t("npn_submissions.errors.not_allowed"), status: 403)
    rescue Submitter::InvalidType
      render_json_error(I18n.t("npn_submissions.errors.invalid_type"), status: 422)
    rescue Submitter::InvalidSubmission => e
      render_json_error(e.message, status: 422)
    rescue => e
      # Any unexpected error (e.g. a post-builder bug) must still return JSON, not
      # a raw HTML 500 the client can't parse. Logged with a backtrace so the real
      # cause is debuggable server-side.
      log_unexpected("preview", e)
      render_json_error(I18n.t("npn_submissions.errors.preview_failed"), status: 500)
    end

    # GET /npn-submissions/daily-limit
    # Whether the current user has already used their daily critique submission,
    # evaluated in the browser timezone (`tz`). Lets the form warn up front while
    # still allowing drafts; never blocks draft creation.
    def daily_limit
      render json: { limit_reached: DailyLimit.reached?(user: current_user, tz_name: params[:tz]) }
    end

    # GET /npn-submissions/descriptive-tags
    # The descriptive tags the submitter may choose from. When a tag group is
    # configured the choices are constrained to that group's tags; otherwise the
    # client falls back to the normal tag chooser (any existing tag).
    def descriptive_tags
      render json: {
               constrained: Policy.descriptive_tags_constrained?,
               tags: Policy.allowed_descriptive_tag_names.sort,
             }
    end

    # POST /npn-submissions/suggest-tags
    # Asks the NPN tag suggester (a small service on the forum's own server)
    # which existing descriptive tags fit the member's photograph. Only
    # suggests: the form shows the tags and the member chooses which to apply.
    # Always answers with a tag list (empty when the feature is off or the
    # suggester fails), so the form never shows an error for an optional helper.
    def suggest_tags
      raise Discourse::InvalidAccess unless Policy.can_submit?(current_user)
      return render(json: { tags: [] }) unless TagSuggester.available?

      upload = Upload.find_by(id: params.require(:upload_id).to_i)
      raise Discourse::NotFound if upload.nil?
      raise Discourse::InvalidAccess if upload.user_id != current_user.id && !current_user.admin?

      RateLimiter.new(
        current_user,
        "npn-suggest-tags-day",
        SiteSetting.npn_submissions_ai_tag_suggestions_daily_limit,
        1.day,
      ).performed!

      render json: { tags: TagSuggester.suggest(upload: upload) }
    rescue RateLimiter::LimitExceeded, TagSuggester::Unavailable
      render json: { tags: [] }
    rescue Discourse::InvalidAccess, Discourse::NotFound, ActionController::ParameterMissing
      raise
    rescue => e
      log_unexpected("suggest_tags", e)
      render json: { tags: [] }
    end

    # GET /npn-submissions/weekly-challenge
    # Current Weekly Challenge info synced from WordPress (cached server-side), or
    # null when sync is unavailable/unconfigured so the panel uses its static
    # fallback. Public challenge info only; never blocks the form on failure.
    def weekly_challenge
      challenge = WeeklyChallengeInfo.current
      limits = WeeklyChallengeInfo.image_limits(challenge)
      challenge = challenge.merge(image_limits: limits) if limits
      render json: {
               challenge: challenge,
               between_challenges: WeeklyChallengeInfo.between_challenges?,
             }
    end

    private

    # Discourse.warn_exception is the idiomatic exception logger for plugins —
    # it talks to Logster with the proper add_with_opts API (passing the
    # backtrace as a separate kwarg rather than stuffing it into the message
    # body, which Logster's processor doesn't tolerate) and has its own rescue
    # so a logger backend failure can never escape this method and turn our
    # structured JSON 500 into a raw HTML 500. The outer rescue here is
    # defence in depth.
    def log_unexpected(action, error)
      Discourse.warn_exception(error, message: "[discourse-npn-submissions] #{action} failed")
    rescue StandardError
      begin
        Rails.logger.warn("[discourse-npn-submissions] #{action} failed: #{error.class}")
      rescue StandardError
        nil
      end
    end

    def submission_params
      permitted = params.permit(:submission_type, :critique_style, :title, data: {})
      {
        submission_type: permitted[:submission_type],
        critique_style: permitted[:critique_style],
        title: permitted[:title],
        data: permitted[:data].to_h,
      }
    end
  end
end
