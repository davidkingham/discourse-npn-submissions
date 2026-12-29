# frozen_string_literal: true

module DiscourseNpnSubmissions
  # The places where Discourse shows, or searches, posts without asking
  # `can_see_post?`. See LockedPosts.
  module LockedPostsExtension
    module Guardian
      def npn_locked_category_ids
        @npn_locked_category_ids ||= LockedPosts.find_category_ids(self)
      end
    end

    # /posts.json and /posts.rss
    module LatestPostsQuery
      def public_posts(before_post_id: nil)
        LockedPosts.exclude(guardian, super, previews: true)
      end
    end

    # The latest posts feed asks for this address as a guest would, and the
    # lockdown plugin's refusal broke the whole feed, for members too.
    module Post
      def canonical_url
        super
      rescue ::CategoryLockdown::NoAccessLocked
        full_url
      end
    end

    # A group's posts and mentions, as a page and as a feed
    module Group
      def filter_posts_for_guardian(result, guardian, options = nil)
        super(LockedPosts.exclude(guardian, result), guardian, options)
      end
    end

    # The openings of posts in a member's activity and reactions: the titles stay
    module PostItemExcerpt
      private

      def can_see_post_item_excerpt?
        topic = object.respond_to?(:category_id) ? object : object.topic
        super && !LockedPosts.locked?(scope, topic)
      end
    end

    # "Your topic is similar to…": the titles stay
    module SimilarTopicSerializer
      def blurb
        LockedPosts.locked?(scope, object.topic) ? "" : super
      end
    end

    module Topic
      def self.prepended(base)
        base.attr_accessor :npn_photograph_only
        base.singleton_class.prepend(ClassMethods)
      end

      # The reply that the summary email shows under a topic
      def best_post
        super if !npn_photograph_only
      end

      module ClassMethods
        # "Your topic is similar to…" looks by title only, not in the opening lines
        def similar_to(title, raw, user = nil)
          raw = nil if LockedPosts.category_ids(::Guardian.new(user)).any?
          super(title, raw, user)
        end

        # The word search of the topic lists and of /filter
        def with_post_keywords(keywords, posts)
          ids = LockedPosts.category_ids(LockedPosts::Visitor.reader || ::Guardian.new)
          return super if ids.empty?

          by_title =
            "post_search_data.search_data @@ " +
              ::Search.ts_query(term: keywords.to_s, weight_filter: "ABC")
          super(
            keywords,
            posts.where(
              "(#{LockedPosts.readable_sql(ids)}) OR (posts.post_number = 1 AND #{by_title})",
            ),
          )
        end
      end
    end

    module TopicQuery
      def default_results(options = {})
        LockedPosts::Visitor.set(reader: @guardian) { super(options) }
      end
    end

    module TopicsFilter
      def filter_from_query_string(query_string, **options)
        LockedPosts::Visitor.set(reader: @guardian) { super(query_string, **options) }
      end
    end

    # Locked topics are still found by title, category and tag.
    module Search
      # Discourse looks for a "#name" that is no category or tag among the words,
      # with a query of its own (`pd1`) that also reads the text of the posts. The
      # AI search uses these filters too.
      def apply_filters(posts)
        found = super
        return found if LockedPosts.category_ids(@guardian).empty?
        found = TopicPreview.without_hidden_posts(found, @guardian) if LockedPosts.previews?
        return found if found.to_sql.exclude?("post_search_data pd1")
        LockedPosts.exclude(@guardian, found)
      end

      def posts_query(limit, **options)
        posts = super
        ids = LockedPosts.category_ids(@guardian)
        return posts if ids.empty?

        readable = LockedPosts.readable_sql(ids, previews: true)
        return posts.where(readable) if @search_context.is_a?(::Topic)

        by_title = ["posts.post_number = 1"]
        if @term.present?
          by_title << "post_search_data.search_data @@ #{ts_query(weight_filter: "ABC")}"
          @term
            .scan(Regexp.new(::Search::PHRASE_MATCH_REGEXP_PATTERN))
            .flatten
            .each do |phrase|
              by_title << ::Post.sanitize_sql_array(["topics.title ILIKE ?", "%#{phrase}%"])
            end
        end
        posts.where("(#{readable}) OR (#{by_title.join(" AND ")})")
      end
    end

    module GroupedSearchResults
      def blurb(post, scope: nil)
        locked = LockedPosts.locked?(scope || ::Guardian.new, post&.topic)
        return "" if locked && !LockedPosts.preview?(post)
        super
      end
    end

    # The opening lines that topic lists carry
    module ListableTopicSerializer
      def include_excerpt?
        super && !LockedPosts.locked?(scope, object)
      end
    end

    module TopicListItemSerializer
      def include_npn_excerpt?
        super && !LockedPosts.locked?(scope, object)
      end
    end

    # Topic lists as text for programs (/latest.md) and as feeds (/latest.rss)
    module TopicLists
      private

      def respond_with_list(list)
        list.topics.each { |topic| topic.excerpt = nil if LockedPosts.locked?(guardian, topic) }
        super
      end

      public

      def render(*args)
        options = args.last
        if @topic_list && options.is_a?(Hash) && options[:formats] == [:rss]
          LockedPosts.keep_photograph_only(guardian, @topic_list.topics)
        end
        super
      end
    end

    # The preview box of a link to a locked topic keeps its words only in locked
    # categories and messages, and only when its writer may read them.
    module Oneboxer
      def local_topic_html(url, route, options)
        html = super
        return html if html.blank? || !LockedPosts.enabled?

        topic = ::Topic.find_by(id: route[:id] || route[:topic_id])
        guest = ::Guardian.new
        return html if !LockedPosts.locked?(guest, topic)

        writer = ::Guardian.new(::User.find_by(id: options[:user_id]))
        page = ::Topic.find_by(id: options[:topic_id])
        page_category_id = page ? page.category_id : options[:category_id].to_i
        for_members =
          page&.private_message? || LockedPosts.category_ids(guest).include?(page_category_id)
        return html if for_members && !LockedPosts.locked?(writer, topic)

        box = Nokogiri::HTML5.fragment(html)
        box.css("blockquote").each { |quote| quote.inner_html = "" }
        box.to_html
      end
    end

    # The calendar and its feed show what an event's post says about it
    module EventsFinder
      def search(user, params = {})
        LockedPosts.exclude(::Guardian.new(user), super)
      end
    end

    # The lockdown plugin lets a topic page through when Discourse would show it
    # in the plain layout made for search engines. That is also the layout of the
    # print view and of very old browsers, and the plugin's note of it stays on
    # the server's thread for whoever comes next. Only a search engine's own
    # request for the page counts here.
    module TopicsController
      def show
        LockedPosts::Visitor.crawler =
          CrawlerDetection.crawler?(request.user_agent, request.get_header("HTTP_VIA"))
        super
      ensure
        LockedPosts::Visitor.crawler = nil
      end

      # The lockdown plugin's own answer, as on the topic page
      def excerpts
        topic = ::Topic.with_deleted.find_by(id: params[:topic_id])
        raise ::CategoryLockdown::NoAccessLocked if LockedPosts.locked?(guardian, topic)
        super
      end
    end

    module TopicView
      def check_and_raise_exceptions(skip_staff_action)
        if LockedPosts.enabled? && !LockedPosts::Visitor.crawler
          ::RequestStore.store[:is_crawler] = false
        end
        super
      end

      # The links that readers followed, from every post of the topic. A preview
      # has the first post alone.
      def links
        try(:npn_preview?) ? [] : super
      end
    end

    # The nested view (off by default) loads the replies by itself, so a preview
    # of a topic would bring them along.
    module TreeLoader
      def initialize(topic:, guardian:)
        raise ::CategoryLockdown::NoAccessLocked if LockedPosts.locked?(guardian, topic)
        super
      end
    end

    TARGETS = {
      "Guardian" => Guardian,
      "LatestPostsQuery" => LatestPostsQuery,
      "Post" => Post,
      "Group" => Group,
      "UserActionSerializer" => PostItemExcerpt,
      "GroupPostSerializer" => PostItemExcerpt,
      "SimilarTopicSerializer" => SimilarTopicSerializer,
      "Topic" => Topic,
      "TopicQuery" => TopicQuery,
      "TopicsFilter" => TopicsFilter,
      "Search" => Search,
      "Search::GroupedSearchResults" => GroupedSearchResults,
      "ListableTopicSerializer" => ListableTopicSerializer,
      "TopicListItemSerializer" => TopicListItemSerializer,
      "ListController" => TopicLists,
      "TagsController" => TopicLists,
      "TopicsController" => TopicsController,
      "TopicView" => TopicView,
      "NestedReplies::TreeLoader" => TreeLoader,
    }
  end
end
