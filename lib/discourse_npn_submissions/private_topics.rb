# frozen_string_literal: true

module DiscourseNpnSubmissions
  # discourse-private-topics keeps the topics of a category for the people who
  # started them and the groups that help them. It answers for one topic at a time
  # (`Guardian#can_see_topic?`), and filters some of the queries with which
  # Discourse picks topics. This gives the queries themselves the same rule, so
  # there is one condition and one place to change it.
  module PrivateTopics
    # Whose topics a reader doesn't get: those in `category_ids`, unless one of
    # `user_ids` started them
    Hidden =
      Struct.new(:category_ids, :user_ids) do
        def any?
          category_ids.any?
        end

        def topic?(topic)
          category_ids.include?(topic.category_id) && user_ids.exclude?(topic.user_id)
        end

        # A condition on the table of topics, under whatever name a query gives it.
        # Topics without a category and rows without a topic pass.
        def sql(topics = "topics")
          return "TRUE" if !any?
          <<~SQL
            (#{topics}.category_id IS NULL OR #{topics}.category_id NOT IN (#{category_ids.join(",")})
             OR #{topics}.user_id IN (#{user_ids.join(",")}))
          SQL
        end
      end

    module_function

    def enabled?
      SiteSetting.npn_submissions_enabled && SiteSetting.npn_submissions_guard_private_topics &&
        defined?(::DiscoursePrivateTopics) && SiteSetting.private_topics_enabled
    end

    def hidden_from(guardian)
      return Hidden.new([], []) if !enabled?
      (guardian || ::Guardian.new).npn_hidden_private_topics
    end

    def hidden?(guardian, topic)
      topic.present? && hidden_from(guardian).topic?(topic)
    end

    def find_hidden(user)
      return Hidden.new([], []) if user&.admin? && SiteSetting.private_topics_admin_sees_all
      category_ids = ::DiscoursePrivateTopics.get_filtered_category_ids(user).map(&:to_i)
      return Hidden.new([], []) if category_ids.empty?
      Hidden.new(category_ids, ::DiscoursePrivateTopics.get_unfiltered_user_ids(user).map(&:to_i))
    rescue StandardError => error
      # That plugin updates with every rebuild. If its questions change, the lists
      # and search must keep working: everyone gets their own topics alone, and the
      # error is in the logs.
      Discourse.warn_exception(error, message: "Private Topics can't be asked who may read")
      private_ids = CategoryCustomField.where(name: "private_topics_enabled").pluck(:category_id)
      Hidden.new(private_ids, [user&.id || Discourse::SYSTEM_USER_ID])
    end

    # Who gets the live messages about a topic. Nil for a topic that everyone reads.
    def audience(topic)
      return if !topic&.category || !hidden?(nil, topic)
      group_ids =
        topic.category.custom_fields["private_topics_allowed_groups"].to_s.split(",").map(&:to_i)
      group_ids << ::Group::AUTO_GROUPS[:admins] if SiteSetting.private_topics_admin_sees_all
      { user_ids: [topic.user_id || Discourse::SYSTEM_USER_ID], group_ids: group_ids.presence }
    end
  end
end
