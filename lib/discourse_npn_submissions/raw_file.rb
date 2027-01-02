# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The unedited raw file (exported as a JPG) that a photographer can show with a
  # critique, and what they say about the edit. It stays out of the post itself:
  # the topic page gets it beside the post and opens it in a viewer, so the
  # finished photograph is the only one in topic lists, emails and search.
  #
  # It can be added, changed or removed at any time the author can edit the post,
  # also after replies, and that leaves the post and its edit history alone.
  module RawFile
    class Invalid < StandardError
    end

    ROLE = "raw_file"
    UPLOAD_KEY = "raw_file_upload_id"
    NOTE_KEY = "raw_file_note"
    COMPARE_KEY = "raw_file_compare"
    KEYS = [UPLOAD_KEY, NOTE_KEY, COMPARE_KEY].freeze

    COMPARE_MODES = %w[slider side_by_side].freeze
    NOTE_MAX_LENGTH = 1000

    module_function

    # An entry to a challenge that asks for a set of images has no one finished
    # photograph to compare with.
    def offered?(submission, topic)
      return false if Submission::RAW_FILE_TYPES.exclude?(submission.submission_type)
      return true unless submission.weekly_challenge?

      WeeklyChallengeInfo.image_limits(Editor.weekly_challenge_snapshot(topic)).nil?
    end

    # Why this raw file can't go with the submission, or nil.
    def problem(submission)
      upload = submission.raw_file_upload
      return if upload.nil?

      if !FileHelper.is_supported_image?(upload.original_filename)
        I18n.t("npn_submissions.errors.raw_file_not_image")
      elsif upload == submission.main_upload
        I18n.t("npn_submissions.errors.raw_file_same")
      end
    end

    def save!(user:, submission_id:, upload_id:, note:, compare:)
      change!(user, submission_id) do |submission|
        submission.data =
          submission.data.merge(
            UPLOAD_KEY => upload_id.to_s.to_i,
            NOTE_KEY => note.to_s,
            COMPARE_KEY => compare.to_s.presence,
          )
        upload = submission.raw_file_upload
        if upload.nil? || Submitter.accessible_uploads(user, [upload]).empty?
          raise Invalid, I18n.t("npn_submissions.errors.raw_file_missing")
        end
        if (problem = problem(submission))
          raise Invalid, problem
        end
      end
    end

    def remove!(user:, submission_id:)
      change!(user, submission_id) { |submission| submission.data = submission.data.except(*KEYS) }
    end

    def change!(user, submission_id)
      submission, post = Editor.load!(user, submission_id)
      raise Editor::NotEditable if !offered?(submission, post.topic)

      submission.with_lock do
        # Before the save moves the date that tells these numbers apart.
        submission.forget_missing_files
        yield submission
        submission.save!
        submission.submission_uploads.where(role: ROLE).delete_all
        persist(submission)
      end
      submission
    end

    def persist(submission)
      upload = submission.raw_file_upload
      return if upload.nil?

      SubmissionUpload.create!(
        submission_id: submission.id,
        upload_id: upload.id,
        role: ROLE,
        position: 0,
        caption: submission.raw_file_note.presence,
      )
    end

    # What the topic page needs to show it.
    def payload(submission)
      raw = submission.raw_file_upload
      finished = submission.main_upload
      return if raw.nil? || finished.nil?

      {
        raw: image(raw),
        finished: image(finished),
        note: submission.raw_file_note.presence,
        compare: submission.raw_file_compare,
        first_impressions: submission.critique_style == "reaction",
      }
    end

    def image(upload)
      {
        id: upload.id,
        url: UrlHelper.cook_url(upload.url, secure: upload.secure?),
        base62_sha1: upload.base62_sha1,
        original_filename: upload.original_filename,
        width: upload.width,
        height: upload.height,
      }
    end

    # No post names these files, so Discourse has to be told that they are in
    # use. Those of a topic that is gone for good don't count.
    def upload_ids_in_use
      SubmissionUpload
        .where(role: ROLE)
        .joins(:submission)
        .where("npn_submissions.topic_id IN (SELECT id FROM topics)")
        .select(:upload_id)
    end
  end
end
