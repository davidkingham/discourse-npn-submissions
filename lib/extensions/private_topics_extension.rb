# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The few places through which Discourse picks the topics that a reader gets.
  # See PrivateTopics.
  module PrivateTopicsExtension
    module Guardian
      def npn_hidden_private_topics
        @npn_hidden_private_topics ||= PrivateTopics.find_hidden(user)
      end

      def filter_allowed_categories(records, **options)
        hidden = PrivateTopics.hidden_from(self)
        hidden.any? ? super.where(hidden.sql) : super
      end
    end

    module Topic
      def self.prepended(base)
        base.singleton_class.prepend(ClassMethods)
      end

      def secure_audience_publish_messages
        PrivateTopics.audience(self) || super
      end

      module ClassMethods
        def secured(guardian = nil, **options)
          hidden = PrivateTopics.hidden_from(guardian)
          hidden.any? ? super.where(hidden.sql) : super
        end

        # Discourse gives an empty list when it finds nothing, and the Private Topics
        # plugin then asks that list for a query.
        def similar_to(...)
          found = super
          found.is_a?(Array) ? ::Topic.where(id: found) : found
        end
      end
    end

    module Search
      def apply_filters(posts)
        hidden = PrivateTopics.hidden_from(@guardian)
        hidden.any? ? super.where(hidden.sql) : super
      end
    end

    module UserAction
      def filter_categories(builder, guardian)
        super
        hidden = PrivateTopics.hidden_from(guardian)
        builder.where(hidden.sql("t")) if hidden.any?
        builder
      end
    end

    module TopicLink
      private

      def apply_link_visibility_filters(builder, guardian, target_topic:, **options)
        super
        hidden = PrivateTopics.hidden_from(guardian)
        builder.where(hidden.sql(target_topic)) if hidden.any?
      end
    end

    module Oneboxer
      # A preview box is made once for everyone who reads the post around it. In a
      # private topic those are its own readers, so it may show that member's
      # topics and what a guest can read.
      def local_topic(url, route, opts)
        topic = super
        return topic if !PrivateTopics.hidden?(nil, topic)

        page = ::Topic.find_by(id: opts[:topic_id])
        topic if page && page.category_id == topic.category_id && page.user_id == topic.user_id
      end
    end

    # Who is writing a reply
    module PresenceChannel
      private

      def fetch_config(**options)
        config = super
        topic_id = name[%r{\A/discourse-presence/reply/(\d+)}, 1]
        audience = PrivateTopics.audience(::Topic.find_by(id: topic_id)) if topic_id
        if audience
          config.allowed_user_ids = audience[:user_ids]
          config.allowed_group_ids = audience[:group_ids]
        end
        config
      end
    end

    TARGETS = {
      "Guardian" => Guardian,
      "Topic" => Topic,
      "Search" => Search,
      "PresenceChannel" => PresenceChannel,
    }
    CLASS_TARGETS = { "UserAction" => UserAction, "TopicLink" => TopicLink, "Oneboxer" => Oneboxer }
  end
end
