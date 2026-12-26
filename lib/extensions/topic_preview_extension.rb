# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The places besides the topic page that hand out posts: the latest posts feed, search, and
  # the topic lists. See TopicPreview for what a reader without a membership is left with.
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
  end
end
