# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The places besides the topic page that hand out posts: the latest posts feed, search, and
  # the topic lists. See TopicPreview for what a reader without a membership is left with.
  # The sitemaps have a hook of their own, in plugin.rb.
  module TopicPreviewExtension
    module LatestPosts
      def public_posts(...)
        TopicPreview.without_hidden_posts(super, guardian)
      end
    end

    module SearchPosts
      private

      def posts_query(...)
        TopicPreview.without_hidden_posts(super, @guardian)
      end
    end

    module TopicLists
      protected

      def default_results(...)
        TopicPreview.without_hidden_topics(super, @guardian)
      end
    end

    # The topics under each category on /categories
    module CategoryTopics
      private

      def relevant_topics_query(...)
        @all_topics = TopicPreview.without_hidden_topics(super, @guardian)
      end
    end

    module Topics
      # The newest topics on the page for an address that doesn't exist. Discourse makes that list
      # once for all readers, so it's the one for a guest.
      def recent(...)
        TopicPreview.without_hidden_topics(super, ::Guardian.new)
      end

      # "Your topic is similar to…"
      def similar_to(title, raw, user = nil)
        topics = super
        return topics if !topics.is_a?(ActiveRecord::Relation)
        TopicPreview.without_hidden_topics(topics, ::Guardian.new(user))
      end
    end
  end
end
