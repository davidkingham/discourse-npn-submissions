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
