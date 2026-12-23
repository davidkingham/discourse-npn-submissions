# frozen_string_literal: true

module DiscourseNpnSubmissions
  module Policy
    module_function

    def enabled?
      SiteSetting.npn_submissions_enabled
    end

    def managed_category_ids
      raw = SiteSetting.npn_submissions_managed_category_ids.to_s
      raw.split("|").map { |id| id.to_i }.reject(&:zero?)
    end

    def managed_category?(category_or_id)
      id =
        (
          if category_or_id.respond_to?(:id)
            category_or_id.id
          else
            category_or_id.to_i
          end
        )
      return false if id.zero?
      managed_category_ids.include?(id)
    end

    def allowed_group_ids
      SiteSetting.npn_submissions_allowed_groups.to_s.split("|").map(&:to_i).reject(&:zero?)
    end

    def in_allowed_group?(user)
      return false if user.blank?
      ids = allowed_group_ids
      return false if ids.empty?
      GroupUser.exists?(group_id: ids, user_id: user.id)
    end

    # Who may use the submission flows. Admins always; otherwise must be in
    # one of the configured groups.
    def can_submit?(user)
      return false if user.blank?
      return false unless enabled?
      return true if user.admin?
      # The submission flow uses PostCreator with skip_guardian/skip_validations,
      # which bypasses core's silence/suspension checks — so enforce them here.
      return false if user.suspended? || user.silenced?
      in_allowed_group?(user)
    end

    # A form stays open, and goes on saving, when someone else signs in in the
    # same browser. Its words must not reach them. `user_id` is whose form it is;
    # a page from before this change doesn't say.
    def own_form?(user, user_id)
      user_id.blank? || user_id.to_i == user.id
    end

    # A signed-in account that could post if it had the right membership: not
    # an admin, not suspended or silenced, just not in an allowed group. Free
    # accounts, lapsed members and Nature Vision-only subscribers all land
    # here. The forum can't tell those three apart (their plans live in
    # Memberful), so /submit sends them to the main site's Member Hub, which
    # shows each account its own next step.
    def needs_membership?(user)
      return false if user.blank?
      return false unless enabled?
      return false if user.admin?
      return false if user.suspended? || user.silenced?
      !in_allowed_group?(user)
    end

    # Whether Setup should lead this member on to the introduction form: they may
    # post, and have no topic of their own in the introductions category yet,
    # however it was made.
    def invite_introduction?(user)
      category_id = SiteSetting.npn_submissions_introduction_category_id.to_i
      return false if category_id.zero?
      return false unless can_submit?(user)
      !Topic.exists?(user_id: user.id, category_id: category_id)
    end

    # --- Descriptive tag constraint --------------------------------------------

    def descriptive_tag_group_names
      SiteSetting
        .npn_submissions_descriptive_tag_group
        .to_s
        .split("|")
        .map(&:strip)
        .reject(&:blank?)
    end

    def descriptive_tags_constrained?
      descriptive_tag_group_names.any?
    end

    # Tag names a submitter may use as descriptive tags, drawn from the
    # configured tag group(s). Empty when unconstrained (any existing tag is
    # allowed).
    def allowed_descriptive_tag_names
      groups = descriptive_tag_group_names
      return [] if groups.empty?

      Tag.joins(:tag_groups).where(tag_groups: { name: groups }).distinct.pluck(:name)
    end

    # Daily critique limit: admins bypass; moderators DO NOT bypass. The
    # limit is about preventing critique-thread flooding by one author, and
    # a moderator submitting critiques counts the same as any other member.
    def bypasses_daily_limit?(user)
      return false if user.blank?
      user.admin?
    end

    # Managed-category composer lock: bypassed by staff (admins AND
    # moderators). Moderators need server-side access to the normal
    # composer in managed categories so secondary creation routes keep
    # working — the `/new-topic?category=…` URL shortcut, scheduled
    # publishing / staging-area flows, the API, automations. The JS
    # initializer continues to hide the default "+ New Topic" button for
    # moderators so the structured submission form remains the visible
    # default; they reach the composer only via these intentional routes.
    def bypasses_managed_category_lock?(user)
      return false if user.blank?
      user.staff?
    end
  end
end
