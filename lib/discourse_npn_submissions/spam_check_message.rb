# frozen_string_literal: true

module DiscourseNpnSubmissions
  # What the spam check of Discourse's AI plugin sends to the AI service about a post.
  #
  # Discourse sends much more, such as the member's email address, location and profile.
  # This doesn't take those out of its text but writes one of its own, so that nothing
  # that Discourse adds or renames in an update can go along. NPN's privacy policy and
  # app tell members what is in here: whoever adds something has to change those too.
  #
  # See "The AI spam check" in the README for why each piece stays or goes.
  module SpamCheckMessage
    MODIFIER = :ai_spam_scanner_target_content_msg
    LAST_TEXT = :npn_spam_check_text

    MAX_POST_LENGTH = 5000
    MAX_QUOTE_LENGTH = 500
    MAX_OTHER_POSTS = 3
    MAX_LINKS = 10
    MAX_LINK_LENGTH = 200
    LINK = %r{(?:https?:)?//[^\s<>"'()\[\]]+|\bwww\.[^\s<>"'()\[\]]+}i

    # A spam verdict silences the member.
    CAUTION = <<~TEXT.squish
      These times are supporting evidence only. They can have innocent causes, such as finding an
      old topic by search, so never treat a post as spam on them alone.
    TEXT

    class << self
      # Discourse asks this of whoever registers a modifier. A plugin would say no while
      # it is turned off, and then the member's details would be sent again.
      def enabled?
        true
      end

      def build(post)
        text = [*topic_lines(post), *author_lines(post), *post_lines(post)].join("\n")
        Thread.current.thread_variable_set(LAST_TEXT, text)
        { type: :user, content: text }
      rescue StandardError
        # The check fails and is tried again later, so nothing is sent. Posting isn't
        # affected.
        tell_staff
        raise
      end

      # The last look before a request leaves the forum, in case Discourse no longer uses
      # what `build` returned, or has added to it. Other messages may go along, since staff
      # can give the AI examples.
      def verify!(prompt)
        text = Thread.current.thread_variable_get(LAST_TEXT)
        sent = prompt.respond_to?(:messages) ? prompt.messages.pluck(:content) : [prompt]
        return if text && sent.include?(text)

        tell_staff
        error =
          "The AI spam check was stopped, because its text isn't the one from " \
            "discourse-npn-submissions. See \"The AI spam check\" in that plugin's README."
        Rails.logger.error(error)
        raise DiscourseAi::Completions::Endpoints::Base::CompletionFailed, error
      end

      private

      # Discourse's own notice on the admin dashboard.
      def tell_staff
        ProblemCheckTracker[:ai_spam_scan_errors].problem!
      end

      def topic_lines(post)
        topic = post.topic || Topic.with_deleted.find(post.topic_id)
        first = post.is_first_post?

        lines = [
          "#{first ? "NEW TOPIC POST" : "REPLY POST"} ANALYSIS",
          "- Topic title: #{topic.title}",
          "- Category: #{topic.category&.name}",
        ]
        first ? lines : [*lines, *quiet_line(post), *answered_lines(post)]
      end

      def quiet_line(post)
        previous =
          Post
            .where(topic_id: post.topic_id, post_type: Post.types[:regular])
            .where("post_number < ?", post.post_number)
            .order(post_number: :desc)
            .pick(:created_at)
        return if !previous

        days = ((post.created_at - previous) / 1.day).floor.clamp(0..)
        "- Days since the previous post: #{days}"
      end

      # Without the name of its author, who has nothing to do with the check, and only if
      # other members can read it.
      def answered_lines(post)
        return if !post.reply_to_post_number

        answered =
          Post.find_by(
            topic_id: post.topic_id,
            post_number: post.reply_to_post_number,
            post_type: Post.types[:regular],
            hidden: false,
          )
        ["\nReplying to this post:", answered.raw.truncate(MAX_QUOTE_LENGTH)] if answered
      end

      # MemberAiRecords finds a member's records by the first two lines.
      def author_lines(post)
        user = post.user
        return if !user

        lines = [
          "\nPost Author Information:",
          "- Username: #{user.username}",
          "- Minutes from signup to this post: #{minutes_between(user.created_at, post.created_at)}",
        ]
        if post.version > 1
          minutes = minutes_between(post.created_at, post.last_version_at)
          lines << "- Edited: #{minutes} minutes after posting"
        end

        others = other_posts(post)
        lines << "- Other recent posts by this author:" if others.any?
        others.each { |raw| lines << "  - #{raw.squish.truncate(MAX_QUOTE_LENGTH)}" }

        lines << CAUTION
      end

      # As in Discourse's own text, nothing from a message or a private category. Replies in
      # members-only topics (LockedPosts) do count: each was checked itself, and the same
      # comment under many critiques is what this is for.
      def other_posts(post)
        return [] if SiteSetting.login_required?

        Post
          .public_posts
          .visible
          .secured(Guardian.new)
          .where(user_id: post.user_id, post_type: Post.types[:regular], user_deleted: false)
          .where.not(id: post.id)
          .order(created_at: :desc)
          .limit(MAX_OTHER_POSTS)
          .pluck(:raw)
      end

      def post_lines(post)
        lines = ["\nPost Content (first #{MAX_POST_LENGTH} chars):\n", post.raw[0, MAX_POST_LENGTH]]

        # Or else a link at the end of a long post would go unseen.
        links = post.raw[MAX_POST_LENGTH..].to_s.scan(LINK).uniq.first(MAX_LINKS)
        if links.any?
          links = links.map { |link| link.truncate(MAX_LINK_LENGTH) }
          lines << "\nLinks in the rest of the post: #{links.join(", ")}"
        end

        lines
      end

      def minutes_between(from, to)
        ((to - from) / 1.minute).floor.clamp(0..)
      end
    end
  end
end
