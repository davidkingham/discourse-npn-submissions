# frozen_string_literal: true

module DiscourseNpnSubmissions
  # discourse-category-lockdown keeps a category's topic pages for the groups it
  # allows, while the lists, titles and photographs stay public. It checks a
  # post one at a time (`Guardian#can_see_post?`). Discourse picks the posts for
  # feeds, search, activity pages and summary emails with SQL, which never asks
  # that question. Everything here gives those places the lockdown plugin's own
  # answer, so there is one rule and one place to change it.
  module LockedPosts
    CategoryStub = Struct.new(:category)

    # Reset after each request. `crawler`: a search engine is asking for a topic
    # page. `reader`: whose topic list is being searched.
    class Visitor < ActiveSupport::CurrentAttributes
      attribute :crawler, :reader
    end

    module_function

    def enabled?
      SiteSetting.npn_submissions_enabled && SiteSetting.npn_submissions_guard_locked_posts &&
        defined?(::CategoryLockdown) && SiteSetting.category_lockdown_enabled
    end

    # The categories whose posts this person may not read.
    def category_ids(guardian)
      return [] if !enabled?
      guardian.npn_locked_category_ids
    end

    def find_category_ids(guardian)
      locked =
        CategoryCustomField.where(name: "lockdown_enabled", value: %w[t true]).select(:category_id)
      categories = Category.where(id: locked).to_a
      Category.preload_custom_fields(categories, %w[lockdown_enabled lockdown_allowed_groups])
      categories.select { |category| locked_category?(guardian, category) }.map(&:id)
    end

    # The lockdown plugin updates with every rebuild. If its question changes, the
    # lists and search must keep working, so everyone but admins gets the titles
    # alone, and the error is in the logs.
    def locked_category?(guardian, category)
      ::CategoryLockdown.is_locked(guardian, CategoryStub.new(category))
    rescue StandardError => error
      Discourse.warn_exception(error, message: "Category Lockdown can't be asked who may read")
      !guardian.is_admin?
    end

    def locked?(guardian, topic)
      topic.present? && category_ids(guardian).include?(topic.category_id)
    end

    # `previews`: for the latest posts and search, which show the first post of a
    # topic that has a preview (see TopicPreview). Everywhere else it stays out.
    def exclude(guardian, posts, previews: false)
      ids = category_ids(guardian)
      ids.empty? ? posts : posts.where(readable_sql(ids, previews:))
    end

    # A condition on `posts`, whatever else a query joins
    def readable_sql(ids, previews: false)
      readable = Post.sanitize_sql_array([<<~SQL, ids])
        NOT EXISTS (
          SELECT 1 FROM topics locked_topics
          WHERE locked_topics.id = posts.topic_id AND locked_topics.category_id IN (?)
        )
      SQL

      previews && previews? ? "(#{readable} OR #{preview_sql})" : readable
    end

    def previews?
      defined?(TopicPreview) && TopicPreview.enabled?
    end

    # Whether readers without a membership get this post as the topic's preview
    def preview?(post)
      previews? && post.post_number == 1 && TopicPreview.shown?(post.topic)
    end

    # A topic whose author keeps it for members, which TopicPreview takes off the
    # topic lists
    def opted_out?(guardian, topic)
      previews? && locked?(guardian, topic) && TopicPreview.opted_out?(topic.user_id)
    end

    # The same as `preview?` for a query: the first posts of the topics in the
    # categories with previews that guests find in the topic lists, which leave out
    # the authors who opted out. A post with anything blurred in it isn't one of
    # them here.
    def preview_sql
      listed =
        TopicQuery
          .new(
            nil,
            limit: false,
            no_definitions: !SiteSetting.show_category_definitions_in_topic_lists,
          )
          .latest_results
          .where(category_id: TopicPreview.category_ids)
          .reorder(nil)
      <<~SQL
        (
          posts.post_number = 1 AND posts.cooked !~ 'class="[^"]*spoiler'
          AND posts.topic_id IN (#{Topic.unscoped.where(id: listed).select(:id).to_sql})
        )
      SQL
    end

    # For feeds and emails that show a topic by its first post: leaves the
    # photograph that the public lists show, and takes the words out. The posts
    # are changed in memory only.
    def keep_photograph_only(guardian, topics)
      topics.each do |topic|
        next if !locked?(guardian, topic)

        topic.npn_photograph_only = true
        next if !(post = topic.first_post)

        image = topic.image_url
        post.readonly!
        post.cooked = image ? %(<p><img src="#{ERB::Util.html_escape(image)}"></p>) : ""
      end
    end
  end
end
