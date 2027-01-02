# frozen_string_literal: true

# name: discourse-npn-submissions
# about: Modern submission flows for Nature Photographers Network critique content.
# version: 0.1.0
# authors: David Kingham
# url: https://github.com/davidkingham/discourse-npn-submissions
# license: MIT

enabled_site_setting :npn_submissions_enabled

register_asset "stylesheets/npn-submissions.scss"
register_asset "stylesheets/npn-photo-form.scss"
register_asset "stylesheets/npn-raw-file.scss"

register_svg_icon "camera"
register_svg_icon "image"
register_svg_icon "left-right"
register_svg_icon "trash-can"
register_svg_icon "arrow-up"
register_svg_icon "arrow-down"
register_svg_icon "grip-lines"
register_svg_icon "cloud-arrow-up"
register_svg_icon "link"
register_svg_icon "circle-info"
register_svg_icon "arrow-left"
register_svg_icon "arrow-right"
register_svg_icon "xmark"
register_svg_icon "film"
register_svg_icon "play"
register_svg_icon "sliders"
register_svg_icon "expand"
register_svg_icon "minus"
register_svg_icon "plus"
register_svg_icon "star"
register_svg_icon "check"
register_svg_icon "question"
register_svg_icon "arrow-turn-up"
register_svg_icon "table-cells-large"
register_svg_icon "rectangle-list"
register_svg_icon "calendar-week"
register_svg_icon "images"
register_svg_icon "seedling"
register_svg_icon "user-plus"
register_svg_icon "circle-question"

module ::DiscourseNpnSubmissions
  PLUGIN_NAME = "discourse-npn-submissions"
end

require_relative "lib/discourse_npn_submissions/engine"

add_admin_route "npn_submissions.admin.title", "npn-submissions"

after_initialize do
  require_relative "app/models/discourse_npn_submissions/submission"
  require_relative "app/models/discourse_npn_submissions/submission_upload"
  require_relative "lib/discourse_npn_submissions/policy"
  require_relative "lib/discourse_npn_submissions/daily_limit"
  require_relative "lib/discourse_npn_submissions/lightroom_handoff"
  require_relative "lib/discourse_npn_submissions/weekly_challenge_info"
  require_relative "lib/discourse_npn_submissions/post_builder"
  require_relative "lib/discourse_npn_submissions/project_post_builder"
  require_relative "lib/discourse_npn_submissions/introduction_post_builder"
  require_relative "lib/discourse_npn_submissions/new_member_image_post_builder"
  require_relative "lib/discourse_npn_submissions/help_post_builder"
  require_relative "lib/discourse_npn_submissions/draft_store"
  require_relative "lib/discourse_npn_submissions/topic_metadata"
  require_relative "lib/discourse_npn_submissions/project_hang"
  require_relative "lib/discourse_npn_submissions/project_images"
  require_relative "lib/discourse_npn_submissions/project_post_images"
  require_relative "lib/discourse_npn_submissions/raw_file"
  require_relative "lib/discourse_npn_submissions/submitter"
  require_relative "lib/discourse_npn_submissions/editor"
  require_relative "lib/discourse_npn_submissions/member_copies"
  require_relative "lib/discourse_npn_submissions/member_ai_records"
  require_relative "lib/extensions/user_extension"
  require_relative "lib/discourse_npn_submissions/spam_check_message"
  require_relative "lib/extensions/spam_check_extension"
  require_relative "lib/discourse_npn_submissions/icc_profile"
  require_relative "lib/discourse_npn_submissions/photograph_details"
  require_relative "lib/discourse_npn_submissions/tag_suggester"
  require_relative "lib/extensions/photograph_details_extension"
  require_relative "lib/extensions/guardian_extension"
  require_relative "lib/extensions/colour_profile_upload_extension"
  require_relative "lib/extensions/heic_upload_extension"
  require_relative "lib/extensions/halved_photograph_extension"
  require_relative "lib/extensions/digest_photographs_extension"
  require_relative "lib/discourse_npn_submissions/locked_posts"
  require_relative "lib/extensions/locked_posts_extension"
  require_relative "lib/extensions/visitor_photographs_extension"
  require_relative "lib/discourse_npn_submissions/private_topics"
  require_relative "lib/extensions/private_topics_extension"
  require_relative "app/serializers/discourse_npn_submissions/submission_serializer"
  require_relative "app/serializers/discourse_npn_submissions/admin_submission_serializer"
  require_relative "app/controllers/discourse_npn_submissions/submissions_controller"
  require_relative "app/controllers/discourse_npn_submissions/drafts_controller"
  require_relative "app/controllers/discourse_npn_submissions/lightroom_controller"
  require_relative "app/controllers/discourse_npn_submissions/admin/submissions_controller"

  # Discourse deletes files that nothing uses, after two days by default. It
  # doesn't look into the drafts of the forms by itself, or at the raw files that
  # are shown beside a post.
  register_upload_unused do |uploads|
    uploads
      .where.not(id: DiscourseNpnSubmissions::DraftStore.upload_ids_in_use)
      .where.not(id: DiscourseNpnSubmissions::RawFile.upload_ids_in_use)
  end

  # A deleted account takes its copies and its AI records along.
  reloadable_patch { |plugin| User.prepend(DiscourseNpnSubmissions::UserExtension) }

  # Merging two accounts deletes the first one. What its member sent belongs to the
  # other from then on. Not `on`, which does nothing while the plugin is turned off.
  # The deletion still would.
  # rubocop:disable Discourse/Plugins/UsePluginInstanceOn
  DiscourseEvent.on(:merging_users) do |source_user, target_user|
    DiscourseNpnSubmissions::MemberCopies.reassign(source_user.id, target_user.id)
    source_user.npn_merged = true
  end
  # rubocop:enable Discourse/Plugins/UsePluginInstanceOn

  # The AI plugin's spam check sends what SpamCheckMessage writes, and nothing else. This
  # also goes while the plugin is turned off, so it isn't the plugin that registers it.
  spam_check_message = DiscourseNpnSubmissions::SpamCheckMessage
  DiscoursePluginRegistry.register_modifier(
    spam_check_message,
    spam_check_message::MODIFIER,
  ) { |_message, post| spam_check_message.build(post) }
  # As below, a spec checks that the classes are there.
  if defined?(::DiscourseAi)
    reloadable_patch do |plugin|
      DiscourseNpnSubmissions::SpamCheckExtension::TARGETS.each do |name, extension|
        name.safe_constantize&.prepend(extension)
      end
    end
  end

  # Only with discourse-category-lockdown, which loads before this plugin. A class
  # that Discourse has removed must not stop the forum from starting, so a spec
  # checks that they are all there.
  if defined?(::CategoryLockdown)
    reloadable_patch do |plugin|
      DiscourseNpnSubmissions::LockedPostsExtension::TARGETS.each do |name, extension|
        name.safe_constantize&.prepend(extension)
      end
      DiscourseNpnSubmissions::VisitorPhotographsExtension::TARGETS.each do |name, extension|
        name.safe_constantize&.prepend(extension)
      end
      Oneboxer.singleton_class.prepend(DiscourseNpnSubmissions::LockedPostsExtension::Oneboxer)
      "DiscourseEvents::Events::Finder".safe_constantize&.singleton_class&.prepend(
        DiscourseNpnSubmissions::LockedPostsExtension::EventsFinder,
      )
    end

    register_modifier(:user_digest_content) do |content, user, _since|
      guardian = Guardian.new(user)
      if DiscourseNpnSubmissions::LockedPosts.category_ids(guardian).any?
        content[:topics] = content[:topics].to_a.reject do |topic|
          DiscourseNpnSubmissions::LockedPosts.opted_out?(guardian, topic)
        end
        DiscourseNpnSubmissions::LockedPosts.keep_photograph_only(guardian, content[:topics])
        content[:posts] = content[:posts].to_a.reject do |post|
          DiscourseNpnSubmissions::LockedPosts.locked?(guardian, post.topic)
        end
      end
      content
    end
  end

  # Only with discourse-private-topics. As above, a spec checks that the classes are there.
  if defined?(::DiscoursePrivateTopics)
    reloadable_patch do |plugin|
      DiscourseNpnSubmissions::PrivateTopicsExtension::TARGETS.each do |name, extension|
        name.safe_constantize&.prepend(extension)
      end
      DiscourseNpnSubmissions::PrivateTopicsExtension::CLASS_TARGETS.each do |name, extension|
        name.safe_constantize&.singleton_class&.prepend(extension)
      end
    end

    register_modifier(:sitemap_topics_query) do |topics|
      hidden = DiscourseNpnSubmissions::PrivateTopics.hidden_from(nil)
      hidden.any? ? topics.where(hidden.sql) : topics
    end
  end

  reloadable_patch { |plugin| Guardian.prepend(DiscourseNpnSubmissions::GuardianExtension) }
  reloadable_patch do |plugin|
    UserNotifications.prepend(DiscourseNpnSubmissions::DigestPhotographsExtension)
  end
  reloadable_patch do |plugin|
    UploadCreator.prepend(DiscourseNpnSubmissions::ColourProfileUploadExtension)
    UploadCreator.prepend(DiscourseNpnSubmissions::HeicUploadExtension)
    UploadCreator.prepend(DiscourseNpnSubmissions::PhotographDetailsExtension)
  end
  # A prepend to a constant that Discourse has removed would stop the forum
  # from starting.
  if defined?(::DiscourseVips)
    reloadable_patch do |plugin|
      DiscourseVips.singleton_class.prepend(DiscourseNpnSubmissions::HalvedPhotographExtension)
    end
  end

  # Tell the page that Category Lockdown sends readers to which topic they opened. This plugin loads
  # after that one, so this check wraps its check and this handler is found before its handler.
  if defined?(::CategoryLockdown::NoAccessLocked)
    require_relative "lib/extensions/locked_topic_extension"

    require_relative "lib/discourse_npn_submissions/topic_preview"
    require_relative "lib/extensions/topic_preview_extension"

    reloadable_patch do |plugin|
      TopicView.prepend(DiscourseNpnSubmissions::LockedTopicExtension)
      SessionController.prepend(DiscourseNpnSubmissions::LockedTopicSignInExtension)
      LatestPostsQuery.prepend(DiscourseNpnSubmissions::TopicPreviewExtension::LatestPosts)
      Search.prepend(DiscourseNpnSubmissions::TopicPreviewExtension::SearchPosts)
      TopicQuery.prepend(DiscourseNpnSubmissions::TopicPreviewExtension::TopicLists)
      CategoryList.prepend(DiscourseNpnSubmissions::TopicPreviewExtension::CategoryTopics)
      Topic.singleton_class.prepend(DiscourseNpnSubmissions::TopicPreviewExtension::Topics)
    end

    preview = DiscourseNpnSubmissions::TopicPreview

    register_modifier(:sitemap_topics_query) do |topics|
      preview.without_hidden_topics(topics, Guardian.new)
    end

    register_user_custom_field_type(preview::OPT_OUT_FIELD, :boolean)
    register_editable_user_custom_field(preview::OPT_OUT_FIELD)

    # Only on a member's own details, and for staff.
    add_to_serializer(
      :user,
      :npn_hide_from_visitors,
      include_condition: -> { scope.user&.id == object.id || scope.is_staff? },
    ) { !!object.custom_fields[preview::OPT_OUT_FIELD] }

    add_to_serializer(:topic_view, :npn_preview, include_condition: -> { object.npn_preview? }) do
      preview.summary(object.topic)
    end

    # The same words for readers whose page is plain HTML, search engines among them.
    register_html_builder("server:topic-show-after-posts-crawler") do |controller|
      topic_view = controller.instance_variable_get(:@topic_view)
      next if !topic_view&.npn_preview?

      count = preview.summary(topic_view.topic)[:reply_count]
      if count > 0
        heading = I18n.t("npn_submissions.topic_preview.heading", count:)
        body = I18n.t("npn_submissions.topic_preview.body")
      else
        heading = I18n.t("npn_submissions.topic_preview.heading_none")
      end
      # The print page is one of these, and someone signed in may have had their trial.
      if !topic_view.guardian.authenticated?
        line = SiteSetting.npn_submissions_guest_line.to_s.strip
        url = SiteSetting.npn_submissions_trial_url.to_s.strip
      end
      link =
        if url.present?
          label = ERB::Util.html_escape(I18n.t("npn_submissions.topic_preview.trial"))
          %(<p><a href="#{ERB::Util.html_escape(url)}">#{label}</a></p>)
        end

      <<~HTML.html_safe
        <div class="npn-preview-panel">
          <h2>#{ERB::Util.html_escape(heading)}</h2>
          <p>#{ERB::Util.html_escape([body, line].reject(&:blank?).join(" "))}</p>
          #{link}
        </div>
      HTML
    end

    register_html_builder("server:before-head-close-crawler") do |controller|
      next if SiteSetting.npn_submissions_topic_preview_search_engines
      next if !controller.instance_of?(::TopicsController)
      next if !controller.instance_variable_get(:@topic_view)&.npn_preview?

      '<meta name="robots" content="noindex">'
    end

    rescue_from(DiscourseNpnSubmissions::LockedTopic) do |locked|
      keys = DiscourseNpnSubmissions::LockedTopic
      topic_url = locked.topic_url
      server_session[keys::OPENED_KEY] = topic_url

      if request.format.json?
        render_json_dump(
          { error: "Payment Required", redirect_url: locked.redirect_url },
          status: 402,
        )
      elsif current_user && server_session[keys::RETURN_KEY] == topic_url
        # They just signed in to read this topic, and their account can't. The page they came from
        # has no words for that, so going back there would look as if signing in had failed.
        server_session.delete(keys::RETURN_KEY)
        redirect_to path("/")
      else
        redirect_to path(locked.redirect_url), allow_other_host: true
      end
    end
  end

  # Register the topic custom fields we attach to successfully created
  # submissions so they typecast correctly on read. See TopicMetadata for the
  # rationale (durable, forward-looking signal for future plugins/features).
  DiscourseNpnSubmissions::TopicMetadata::INTEGER_FIELDS.each do |key|
    Topic.register_custom_field_type(key, :integer)
  end
  DiscourseNpnSubmissions::TopicMetadata::STRING_FIELDS.each do |key|
    Topic.register_custom_field_type(key, :string)
  end
  # :json gives us back a real Array on read, which is what the critique
  # reply plugin expects for the original image upload-id list. (The legacy
  # array-of-string custom-field shape is deprecated in current Discourse.)
  DiscourseNpnSubmissions::TopicMetadata::JSON_FIELDS.each do |key|
    Topic.register_custom_field_type(key, :json)
  end
  # :boolean gives us back a real true/false on read for the processing-
  # examples opt-out the critique reply plugin consumes.
  DiscourseNpnSubmissions::TopicMetadata::BOOLEAN_FIELDS.each do |key|
    Topic.register_custom_field_type(key, :boolean)
  end

  add_to_serializer(:current_user, :can_npn_submit) do
    DiscourseNpnSubmissions::Policy.can_submit?(object)
  end

  # True for a signed-in account that can't post only because it isn't in an
  # allowed group (free, lapsed or Nature Vision-only). /submit then points it
  # to the Member Hub instead of a bare "no permission" line.
  add_to_serializer(:current_user, :npn_submit_needs_membership) do
    DiscourseNpnSubmissions::Policy.needs_membership?(object)
  end

  # Setup reads this after Save. Only on a member's own details, so that nobody
  # else's profile costs a query.
  add_to_serializer(
    :user,
    :npn_invite_introduction,
    include_condition: -> { scope.user&.id == object.id },
  ) { DiscourseNpnSubmissions::Policy.invite_introduction?(object) }

  # Expose the photographer's processing-examples preference on topic view so
  # discourse-npn-critique-reply can show/hide its Processing Example controls
  # without re-reading custom fields. Missing — older critique topics, or
  # types that never offered the choice — is treated as allowed (true).
  add_to_serializer(:topic_view, :npn_processing_examples_allowed) do
    raw =
      object.topic.custom_fields[
        DiscourseNpnSubmissions::TopicMetadata::PROCESSING_EXAMPLES_ALLOWED_KEY
      ]
    raw.nil? ? true : raw
  end

  # Expose the photographer's STRUCTURED request/narrative fields on topic
  # view, sourced live from the submission row (the source of truth) — NOT
  # duplicated into topic custom fields, honoring TopicMetadata's "no
  # freeform text in custom fields" contract. discourse-npn-critique-reply
  # consumes these to pin the "Feedback Requested" ask above the critique
  # field and to build its Photographer's Notes panel from structured
  # sections instead of parsing the cooked OP body.
  #
  # Read-only and cheap: ONE memoized row lookup per topic view, and only
  # for topics that are actually submissions (gated on the preloaded
  # `npn_submission_type` custom field, so non-submission topics never
  # touch the DB). Values are the raw markdown the photographer authored;
  # the client cooks/sanitizes them through Discourse's pipeline for
  # display. nil when there is no submission row (pre-plugin / imported /
  # hand-authored topics) or the optional field was left blank.
  module ::DiscourseNpnSubmissions
    module TopicViewSerializerExtension
      # Memoized so every npn_* narrative attribute below shares ONE query.
      # `defined?` guard caches a nil result too (no re-query for
      # non-submission topics).
      def npn_submission_row
        return @npn_submission_row if defined?(@npn_submission_row)

        @npn_submission_row =
          if object
               .topic
               &.custom_fields
               &.[](DiscourseNpnSubmissions::TopicMetadata::SUBMISSION_TYPE_KEY)
               .present?
            DiscourseNpnSubmissions::Submission.find_by(topic_id: object.topic.id)
          end
      end
    end
  end
  module ::DiscourseNpnSubmissions
    module TopicViewSerializerExtension
      # A project topic without a submission row that should still get the
      # project tools: tagged with the fallback tag (default "project").
      def npn_project_fallback_topic?
        return @npn_project_fallback_topic if defined?(@npn_project_fallback_topic)

        tag = SiteSetting.npn_submissions_project_fallback_tag.to_s.strip.downcase
        @npn_project_fallback_topic =
          tag.present? && npn_submission_row.nil? &&
            object.topic.tags.any? { |t| t.name.downcase == tag }
      end

      # The fields below follow the first post's visibility, as Discourse does.
      # The post is normally on the page already; only later pages look it up.
      def npn_first_post_visible?
        return @npn_first_post_visible if defined?(@npn_first_post_visible)

        post = object.posts.find(&:is_first_post?) || object.topic.first_post_with_deleted
        @npn_first_post_visible = post.present? && !post.user_deleted && scope.can_see_post?(post)
      end

      def npn_submission_editable?
        return @npn_submission_editable if defined?(@npn_submission_editable)

        @npn_submission_editable =
          scope.user.present? && npn_submission_row.present? &&
            DiscourseNpnSubmissions::Editor.editable_by?(scope.user, npn_submission_row)
      end
    end
  end

  reloadable_patch do |_plugin|
    TopicViewSerializer.prepend(DiscourseNpnSubmissions::TopicViewSerializerExtension)
  end

  # Serialized attribute → submission `data.fields.<key>`. The ask lives
  # under `feedback_requested` for BOTH standard and in-depth styles (the
  # OP post merely re-heads it to "Where Feedback Would Help Most" for
  # in-depth); reaction style has no `feedback_requested` — its ask is
  # `questions_for_viewers`.
  {
    npn_about_this_image: "about_this_image",
    npn_technical_details: "technical_details",
    npn_creative_intent: "creative_intent",
    npn_creative_direction: "creative_direction",
    npn_questions_for_viewers: "questions_for_viewers",
    npn_feedback_after: "feedback_after",
  }.each do |attr, field_key|
    add_to_serializer(
      :topic_view,
      attr,
      include_condition: -> { npn_submission_row.present? && npn_first_post_visible? },
      # `.presence` normalizes blank/absent optional fields to nil (the model
      # returns "" for a missing key) so the client gets a clean null rather
      # than an empty string.
    ) { npn_submission_row.field(field_key).presence }
  end

  # The photographer's "ask". Standard/in-depth store it under
  # `feedback_requested`; the New Members Area image form stores the same intent
  # under `feedback` (its heading is "Feedback Welcome", not "Feedback
  # Requested"). Fall back to `feedback` so the critique workspace's pinned ask
  # is populated for new-member images too. `feedback_requested` wins when both
  # exist, and no other type carries a `feedback` key, so the fallback only ever
  # fires for new-member images.
  add_to_serializer(
    :topic_view,
    :npn_feedback_requested,
    include_condition: -> { npn_submission_row.present? && npn_first_post_visible? },
  ) do
    npn_submission_row.field("feedback_requested").presence ||
      npn_submission_row.field("feedback").presence
  end

  # The submission id behind this topic when the current user may reopen it in
  # the submission form ("Edit with form" on the first post). Omitted when the
  # topic has no submission row, its type has no edit mode yet, or Discourse
  # wouldn't let this user edit the first post. The edit endpoints re-check.
  add_to_serializer(
    :topic_view,
    :npn_edit_submission_id,
    include_condition: -> { npn_submission_editable? },
  ) { npn_submission_row.id }

  # The raw file behind the finished photograph, for members (see RawFile). A
  # visitor preview of a locked topic leaves it out.
  add_to_serializer(
    :topic_view,
    :npn_raw_file,
    include_condition: -> do
      scope.user.present? && npn_submission_row&.status == "submitted" && npn_first_post_visible? &&
        !(object.respond_to?(:npn_preview?) && object.npn_preview?) && npn_raw_file.present?
    end,
  ) { @npn_raw_file ||= DiscourseNpnSubmissions::RawFile.payload(npn_submission_row) }

  # What its author needs to add one, change it or remove it.
  add_to_serializer(
    :topic_view,
    :npn_raw_file_editor,
    include_condition: -> do
      npn_submission_editable? && npn_submission_row.main_upload.present? &&
        DiscourseNpnSubmissions::RawFile.offered?(npn_submission_row, object.topic)
    end,
  ) do
    {
      submission_id: npn_submission_row.id,
      finished: DiscourseNpnSubmissions::RawFile.image(npn_submission_row.main_upload),
      first_impressions: npn_submission_row.critique_style == "reaction",
    }
  end

  # The numbered building blocks of an image-method project (originals plus
  # alternates), for the reply composer's project strip and the
  # Suggest-a-Sequence builder. Omitted for every other topic, including
  # PDF/URL projects. See ProjectImages for the numbering contract.
  #
  # Project topics with no submission row (posted before the current form, or
  # by hand) fall back to images read from the first post when they carry the
  # `npn_submissions_project_fallback_tag` tag; see ProjectPostImages.
  add_to_serializer(
    :topic_view,
    :npn_project_images,
    include_condition: -> do
      (npn_submission_row&.project? || npn_project_fallback_topic?) && npn_first_post_visible?
    end,
  ) do
    # A form submission with no usable images (link/PDF method, or images
    # added to the post afterwards) still falls back to reading the post. So
    # does one that isn't marked as posted, since its member can change it.
    from_submission =
      if npn_submission_row&.project? && npn_submission_row.status == "submitted"
        DiscourseNpnSubmissions::ProjectImages.build(npn_submission_row, topic: object.topic)
      end
    from_submission || DiscourseNpnSubmissions::ProjectPostImages.build(object.topic)
  end

  # Changing the WordPress endpoint should refetch, not keep serving the old
  # site's cached challenge.
  on(:site_setting_changed) do |name, _old_value, _new_value|
    if name == :npn_submissions_weekly_challenge_api_url
      DiscourseNpnSubmissions::WeeklyChallengeInfo.clear_cache
    end
  end

  Discourse::Application.routes.append { mount ::DiscourseNpnSubmissions::Engine, at: "/" }
end
