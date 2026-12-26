# frozen_string_literal: true

module DiscourseNpnSubmissions
  # What a reader without a membership gets from a topic in a category that Category Lockdown
  # locks: the first post and nothing after it. The replies are left out here, on the server, so
  # no page, feed or search result hands them to a reader who can't open the topic.
  #
  # A member can keep their own topics out of it with a preference. Those topics also leave the
  # topic lists of readers without a membership.
  module TopicPreview
    OPT_OUT_FIELD = "npn_hide_from_visitors"
    LOCKED_VALUES = %w[true t].freeze

    OPTED_OUT_USER_IDS_SQL = <<~SQL.squish
      SELECT ucf.user_id
        FROM user_custom_fields ucf
       WHERE ucf.name = '#{OPT_OUT_FIELD}'
         AND ucf.value IN ('t', 'true')
    SQL

    def self.enabled?
      SiteSetting.npn_submissions_enabled && SiteSetting.npn_submissions_topic_preview_enabled &&
        defined?(::CategoryLockdown) && SiteSetting.category_lockdown_enabled
    end

    def self.locked?(guardian, topic)
      enabled? && topic.present? && ::CategoryLockdown.is_locked(guardian, topic)
    end

    # The categories the forms post photographs and projects to. Every other locked category keeps
    # the answer it had before previews: its first posts are for members too.
    def self.category_ids
      [
        SiteSetting.npn_submissions_critique_category_id,
        SiteSetting.npn_submissions_project_category_id,
      ].map(&:to_i).select(&:positive?).uniq
    end

    # A topic in another category, one that guests can't find in the topic lists, and one whose
    # photograph is blurred keep the answer they had before: the reader is sent away.
    def self.shown?(topic)
      category_ids.include?(topic.category_id) && !opted_out?(topic.user_id) &&
        LockedTopic.listed_for_guests?(topic)
    rescue StandardError => e
      Discourse.warn_exception(e, message: "Couldn't decide on a preview for topic #{topic.id}")
      false
    end

    def self.opted_out?(user_id)
      user_id.present? &&
        UserCustomField.where(user_id:, name: OPT_OUT_FIELD, value: LOCKED_VALUES).exists?
    end

    # The same answer as CategoryLockdown.is_locked, for every category at once.
    def self.locked_category_ids(guardian)
      return [] if !enabled? || guardian.is_admin?

      fields =
        CategoryCustomField.where(name: %w[lockdown_enabled lockdown_allowed_groups]).pluck(
          :category_id,
          :name,
          :value,
        )
      locked =
        fields.filter_map do |id, name, value|
          id if name == "lockdown_enabled" && LOCKED_VALUES.include?(value)
        end
      return [] if locked.empty?

      group_names = guardian.user ? guardian.user.groups.pluck(:name) : []
      allowed =
        fields.filter_map do |id, name, value|
          id if name == "lockdown_allowed_groups" && value.to_s.split(",").intersect?(group_names)
        end

      locked - allowed
    end

    # For a query of posts joined to `topics`: drops the replies in locked categories, and every
    # post of a topic whose author opted out. A message has no category, and in SQL that is neither
    # in the list nor outside it, so messages are named.
    def self.without_hidden_posts(posts, guardian)
      ids = locked_category_ids(guardian)
      return posts if ids.empty?

      posts.where.not(<<~SQL, ids)
        topics.category_id IS NOT NULL AND topics.category_id IN (?)
        AND (posts.post_number > 1 OR topics.user_id IN (#{OPTED_OUT_USER_IDS_SQL}))
      SQL
    end

    # For a query of topics: drops the topics of authors who opted out, in locked categories.
    def self.without_hidden_topics(topics, guardian)
      ids = locked_category_ids(guardian)
      return topics if ids.empty?

      topics.where.not(<<~SQL, ids)
        topics.category_id IS NOT NULL AND topics.category_id IN (?)
        AND topics.user_id IN (#{OPTED_OUT_USER_IDS_SQL})
      SQL
    end

    # What the panel under the first post says about the replies the reader can't see. It calls them
    # critiques, so the photographer's own answers don't count.
    def self.summary(topic)
      replies =
        topic
          .posts
          .where(post_type: Post.types[:regular], hidden: false)
          .where("post_number > 1")
          .where.not(user_id: topic.user_id)
      first_reply_at = replies.minimum(:created_at)

      {
        reply_count: replies.count,
        first_reply_after: first_reply_at && (first_reply_at - topic.created_at).to_i,
      }
    end
  end
end
