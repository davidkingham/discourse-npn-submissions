# frozen_string_literal: true

module DiscourseNpnSubmissions
  # CRUD for a user's draft submissions. Every method is scoped to the owning
  # user, so one user can never read or mutate another user's draft. Multiple
  # drafts per user are supported.
  module DraftStore
    WRITABLE_ATTRS = %i[submission_type critique_style title data client_timezone].freeze

    # Statuses the user can resume in their form's draft panel. "draft" is
    # the normal in-progress state; "failed" lets a user recover a
    # submission that errored at create time (e.g. an upload-attach
    # failure) instead of silently losing their work. Loading a failed
    # submission re-opens the form pre-filled and lets the user resubmit.
    # The admin dashboard's "Failed" tab queries Submission.failed
    # directly and is unaffected.
    RESUMABLE_STATUSES = %w[draft failed].freeze

    # The form that wrote a draft last, kept in the draft's `data`.
    SAVED_BY_KEY = "saved_by"

    # The forms send a UUID, which is 36.
    FORM_KEY_LENGTH = 64

    # Every key that holds a file ends like this: "upload_id" of a photograph,
    # "pdf_upload_id", "hang_order_image_upload_ids" and so on.
    UPLOAD_KEY = /upload_ids?\z/

    module_function

    def list(user)
      Submission.for_user(user).where(status: RESUMABLE_STATUSES).order(updated_at: :desc)
    end

    # Raises ActiveRecord::RecordNotFound if the draft does not exist or is not
    # owned by `user`.
    def find(user, id)
      Submission.for_user(user).where(status: RESUMABLE_STATUSES).find(id)
    end

    def create(user, attrs)
      attrs = attrs.symbolize_keys
      Submission.create!(
        user_id: user.id,
        status: "draft",
        submission_type: attrs[:submission_type],
        critique_style: attrs[:critique_style],
        title: attrs[:title],
        data: attrs[:data] || {},
        client_timezone: attrs[:client_timezone],
      )
    end

    # Saves what is in a form. One draft can be open on two devices or in two
    # tabs, so a form only writes over words it knows: those it wrote itself
    # (`form_key`, which each form makes up) or those it opened (`seen_at`, the
    # draft's updated_at). Otherwise its words become a second draft.
    #
    # The key also finds the form's draft when the form doesn't know the id, as
    # when an answer was lost or the page was closing. So a save that is sent
    # twice never makes two drafts. A page from before this change sends no key
    # and writes over the draft, as it always did.
    #
    # Makes a new draft when `id` is blank or was discarded. Raises
    # ActiveRecord::RecordNotFound when the draft was submitted or isn't the
    # user's.
    def save(user, id, attrs, form_key: nil, seen_at: nil)
      attrs = attrs.symbolize_keys.slice(*WRITABLE_ATTRS).compact

      DistributedMutex.synchronize("npn_submissions_drafts_#{user.id}") do
        Submission.transaction do
          own = saved_by(user, form_key)
          draft = own || Submission.lock.find_by(id: id)
          next create(user, signed(attrs, form_key)) if draft.nil?
          raise ActiveRecord::RecordNotFound unless resumable_by?(user, draft)

          known = own || form_key.blank? || draft.updated_at.as_json == seen_at
          draft.assign_attributes(signed(attrs, draft.data[SAVED_BY_KEY]))
          next draft unless draft.changed?
          next create(user, signed(attrs, form_key)) unless known

          draft.update!(signed(attrs, form_key))
          draft
        end
      end
    end

    def destroy(user, id)
      find(user, id).destroy!
    end

    # The files that the drafts of all members name. Only a draft knows of its
    # files until it is posted, so Discourse has to be told of them, or it
    # deletes them. They are kept for as long as the draft is. An account that
    # was deleted before MemberCopies left drafts behind that nobody can open,
    # and those don't count.
    def upload_ids_in_use
      Submission
        .joins(:user)
        .where(status: RESUMABLE_STATUSES)
        .in_batches
        .flat_map { |drafts| upload_ids_in(drafts.pluck(:data)) }
        .uniq
    end

    # Files in a key of their own, and photographs and other files in the text.
    def upload_ids_in(data)
      upload_ids_by_key(data) | Upload.extract_upload_ids(data.to_json)
    end

    def upload_ids_by_key(data)
      case data
      when Array
        data.flat_map { |value| upload_ids_by_key(value) }
      when Hash
        data.flat_map do |key, value|
          next upload_ids_by_key(value) unless key.match?(UPLOAD_KEY)
          Array.wrap(value).map { |id| id.to_s.to_i }.select(&:positive?)
        end
      else
        []
      end
    end

    def saved_by(user, form_key)
      return if form_key.blank?
      Submission.for_user(user).lock.find_by("data->>'#{SAVED_BY_KEY}' = ?", short_key(form_key))
    end

    def short_key(form_key)
      form_key.to_s.first(FORM_KEY_LENGTH)
    end

    def resumable_by?(user, draft)
      draft.user_id == user.id && RESUMABLE_STATUSES.include?(draft.status)
    end

    def signed(attrs, form_key)
      return attrs if attrs[:data].nil?
      data = attrs[:data].to_h.stringify_keys.except(SAVED_BY_KEY)
      data[SAVED_BY_KEY] = short_key(form_key) if form_key.present?
      attrs.merge(data: data)
    end
  end
end
