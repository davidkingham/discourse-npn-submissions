# frozen_string_literal: true

module DiscourseNpnSubmissions
  # What Discourse's AI plugin keeps of a member. Its spam check saves the first
  # posts of every new member with their name, and with their email address in the
  # records from before SpamCheckMessage, in two places: `ai_spam_logs`, which
  # nothing ever deletes, and the log of requests to the AI service,
  # `ai_api_audit_logs`. When an account is deleted, the AI plugin
  # deletes only the requests that the member made. The spam check makes its
  # requests under an account of its own.
  #
  # A record goes when it is about the member, and stays when it is about anyone
  # else or when that isn't certain. The post that it belongs to can't decide that
  # alone: staff delete a member's replies for good before they delete the account,
  # and give the first posts to an account of NPN's own. So this also reads whom
  # the record names as the author (see AUTHOR).
  #
  # Does nothing on a forum without the AI plugin.
  class MemberAiRecords
    # From SpamCheckMessage, and in older records from Discourse's own
    # SpamScanner.build_target_content_msg, which also has the email address. In a
    # request it is part of a JSON text, where a line break is written as \n.
    LINE_BREAK = /(?:\n|\\+n)/
    AUTHOR =
      /
        Post\ Author\ Information:#{LINE_BREAK}
        -\ Username:\ (.{0,300}?)#{LINE_BREAK}+
        (?:-\ Email:\ (.{0,300}?)#{LINE_BREAK})?
      /x

    # The log also holds the requests of every other feature.
    SPAM_CHECK_REQUESTS = "spam_detection%"

    def self.delete_all(user)
      new(user).delete_all
    end

    def initialize(user)
      @user = user
    end

    def delete_all
      delete_spam_logs
      delete_requests
    end

    private

    def delete_spam_logs
      return if !table?("AiSpamLog")

      logs = since_they_joined(AiSpamLog)
      logs = logs.where(post_id: post_ids).or(logs.merge(naming_the_member(AiSpamLog, :payload)))
      logs =
        logs
          .pluck(:id, :post_id, :payload, :created_at)
          .select { |_, *log| about_the_member?(*log) }

      AiSpamLog.where(id: logs.map(&:first)).delete_all
    end

    def delete_requests
      return if !table?("AiApiAuditLog")

      AiApiAuditLog.where(user_id: @user.id).delete_all
      AiApiAuditLog.where(post_id: post_ids).delete_all

      checks = since_they_joined(AiApiAuditLog).where("feature_name LIKE ?", SPAM_CHECK_REQUESTS)
      checks =
        checks.where("feature_context->>'post_id' IN (?)", post_ids.map(&:to_s)).or(
          checks.merge(naming_the_member(AiApiAuditLog, :raw_request_payload)),
        )
      checks =
        checks
          .pluck(:id, Arel.sql("feature_context->>'post_id'"), :raw_request_payload, :created_at)
          .select { |_, post_id, *check| about_the_member?(post_id.to_i, *check) }

      AiApiAuditLog.where(id: checks.map(&:first)).delete_all
    end

    def table?(name)
      name.safe_constantize&.table_exists?
    end

    # Someone else can have had the same name before that.
    def since_they_joined(model)
      model.where("#{model.table_name}.created_at >= ?", @user.created_at)
    end

    # Posts that staff deleted count too, and so do the first posts that the member
    # wrote and that staff took over. What another member took over is theirs now.
    def post_ids
      @post_ids ||=
        begin
          first_posts =
            Post.with_deleted.where(topic_id: MemberCopies.topic_ids(@user.id), post_number: 1)
          staff = User.where("admin OR moderator OR id < 0").select(:id)

          Post.with_deleted.where(user_id: @user.id).pluck(:id) |
            first_posts.where(user_id: nil).or(first_posts.where(user_id: staff)).pluck(:id)
        end
    end

    # Only to read fewer records. These words can also be in someone else's post,
    # so about_the_member? decides.
    def naming_the_member(model, column)
      words = emails + usernames.map { |name| "- Username: #{name}" }
      words |= words.map { |word| word.to_json[1..-2] }
      patterns = words.map { |word| "%#{model.sanitize_sql_like(word)}%" }

      model.where("#{column} ILIKE ANY (ARRAY[?])", patterns)
    end

    def about_the_member?(post_id, text, at)
      authors = authors_in(text)

      if post_ids.include?(post_id)
        # Before it was the member's, the post can have been someone else's.
        authors.empty? ||
          authors.any? { |author| the_member?(*author, at) || !someone_else?(*author, at) }
      else
        # A post can quote these lines. Then it isn't certain whose record it is.
        authors.one? && the_member?(*authors.first, at)
      end
    end

    # An address alone isn't enough when the name is someone else's: Discourse
    # forgets after a month, or never knows, that someone had an address before. A name
    # alone is enough when it was theirs at the time.
    def the_member?(username, email, at)
      return owner_id_of(username, at) == @user.id if !email

      if usernames.include?(username)
        emails.include?(email) ||
          (owner_id_of(username, at) == @user.id && !someone_else?(username, email, at))
      else
        emails.include?(email) && !others_name?(username)
      end
    end

    # Whether another account has this name or address, or is known to have had it.
    def someone_else?(username, email, at)
      return [nil, @user.id].exclude?(owner_id_of(username, at)) if !email

      others_email?(email) || others_name?(username)
    end

    # Nobody else can have the same name at the same time. The first change after that
    # which has the name tells: it was either given up by its owner, or taken when nobody
    # had it, as after a merge, which isn't noted. Then, and without any owner now, this
    # is nil.
    def owner_id_of(username, at)
      user_id, previous_name =
        renames
          .where("created_at > ?", at)
          .where("lower(previous_value) = :name OR lower(new_value) = :name", name: username)
          .order(:created_at, :id)
          .pick(:target_user_id, :previous_value)

      if user_id
        user_id if User.normalize_username(previous_name) == username
      else
        User.where(username_lower: username).where("created_at <= ?", at).pick(:id)
      end
    end

    def others_name?(username)
      User.where.not(id: @user.id).exists?(username_lower: username) ||
        renames
          .where.not(target_user_id: @user.id)
          .where("lower(previous_value) = ?", username)
          .exists?
    end

    def others_email?(email)
      [[UserEmail, "email"], [EmailChangeRequest, "old_email"]].any? do |model, column|
        model.where.not(user_id: @user.id).where("lower(#{column}) = ?", email).exists?
      end
    end

    def authors_in(text)
      text
        .to_s
        .scan(AUTHOR)
        .map do |name, email|
          [User.normalize_username(unescape(name)), email && unescape(email).downcase]
        end
        .uniq
    end

    # Text that isn't valid, or that the database can't look up, stays as it was written.
    def unescape(value)
      text = JSON.parse(%("#{value}"))
      text.valid_encoding? && text.exclude?("\0") ? text : value
    rescue JSON::ParserError
      value
    end

    def renames
      UserHistory.where(action: UserHistory.actions[:change_username])
    end

    # The names and addresses that they used before count too, as far as Discourse
    # knows them. An address that someone else is known to have had doesn't.
    def usernames
      @usernames ||=
        [
          @user.username,
          *renames.where(target_user_id: @user.id).pluck(:previous_value),
        ].compact_blank.map { |name| User.normalize_username(name) }.uniq
    end

    def emails
      @emails ||=
        [
          *@user.user_emails.pluck(:email),
          *EmailChangeRequest.where(user_id: @user.id).pluck(:old_email),
        ].compact_blank.map(&:downcase).uniq.reject { |email| others_email?(email) }
    end
  end
end
