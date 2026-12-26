# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Category Lockdown sends a reader without access to the redirect address of the topic's category,
  # which says nothing about the topic. An address with `from=forum` leads to a page that can name
  # it, so this adds the topic's number: ?from=forum&topic=123. That page asks this forum about the
  # number as a guest and shows what the public topic lists show.
  #
  # Only a topic that guests can find in those lists gets a number.
  #
  # A reader who is signed in here gets `signed-in=forum` as well, whatever the topic. They already
  # have an account (a former member, say), so that page can show them other words than a guest. A
  # page that doesn't know the mark shows what it always did.
  class LockedTopic < ::CategoryLockdown::NoAccessLocked
    # Two notes in the reader's session, each for an hour: the topic they were turned away from
    # last, and the topic a sign-in is on its way back to, from a page with no words for an account
    # that can't read it.
    OPENED_KEY = "npn_locked_topic_opened"
    RETURN_KEY = "npn_locked_topic_return"

    attr_reader :topic, :redirect_url

    def initialize(topic, redirect_url, listed)
      super()
      @topic = topic
      @redirect_url = redirect_url
      @listed = listed
    end

    # Where a sign-in goes back to. The usual address holds the title, so a topic that isn't in the
    # lists gets the short one, and Discourse adds the title for a reader who can open it.
    def topic_url
      @listed ? topic.relative_url : topic.slugless_url
    end

    # nil when Category Lockdown's own answer should stand. That includes any error here.
    def self.for(topic, user)
      return if !SiteSetting.npn_submissions_enabled

      url =
        topic.category.custom_fields["redirect_url"] || SiteSetting.category_lockdown_redirect_url
      uri = URI.parse(url)
      return if URI.decode_www_form(uri.query.to_s).exclude?(%w[from forum])

      uri.query += "&topic=#{topic.id}" if (listed = listed_for_guests?(topic))
      uri.query += "&signed-in=forum" if user
      new(topic, uri.to_s, listed) if listed || user
    rescue StandardError => e
      Discourse.warn_exception(
        e,
        message: "Couldn't add to the redirect address of topic #{topic.id}",
      )
      nil
    end

    # The same question as /latest.json?topic_ids=123, asked as a guest. A topic with a blurred
    # photograph counts as not listed.
    def self.listed_for_guests?(topic)
      no_definitions = !SiteSetting.show_category_definitions_in_topic_lists

      TopicQuery.new(nil, topic_ids: [topic.id], no_definitions:).latest_results.exists? &&
        Nokogiri::HTML5.fragment(topic.first_post&.cooked).at_css(".spoiler img").nil?
    end
  end

  module LockedTopicExtension
    def npn_preview?
      !!@npn_preview
    end

    def check_and_raise_exceptions(skip_staff_action)
      begin
        super
        # Category Lockdown lets a locked topic through for anything it takes for a search engine,
        # and that mark can be left over from an earlier request. With previews on, this decides.
        return if !TopicPreview.locked?(@guardian, @topic)
      rescue ::CategoryLockdown::NoAccessLocked => e
        locked_out = e
      end

      if TopicPreview.enabled?
        return @npn_preview = true if TopicPreview.shown?(@topic)
      elsif ::RequestStore.store[:is_crawler]
        # Category Lockdown sets this mark when it shows a topic.
        raise locked_out
      end

      raise LockedTopic.for(@topic, @user) || locked_out || ::CategoryLockdown::NoAccessLocked.new
    end

    # Who wrote in the topic, and how often. Discourse counts them past the scope below.
    def post_counts_by_user
      npn_preview? ? {} : super
    end

    private

    # A preview is the first post alone. Every way a topic loads its posts goes through here, so
    # the page, its print and feed forms and a request for posts by id all leave the replies out.
    def apply_default_scope(scope)
      npn_preview? ? super.where("posts.post_number = 1") : super
    end
  end

  # The Sign in button on the page that names the topic is /session/sso?return_path=%2F, and this
  # takes the reader back to the topic, once.
  #
  # The forum's own Log in button often sends the same address. By then the reader has moved on, so
  # a press on the forum goes back to the topic it was made on, a preview for example. Discourse
  # means to do that itself, with the cookie `destination_url`, but on a topic page the browser
  # keeps that cookie for addresses under /t and never sends it here. One that does arrive is older
  # than the press. A press on any other page of the forum stays as Discourse has it.
  #
  # A page that adds `hub=1` has words for a reader who still can't open the topic, so they are sent
  # there again. From any other page they end on the forum's first page.
  module LockedTopicSignInExtension
    def sso
      topic_url = server_session[LockedTopic::OPENED_KEY]
      server_session.delete(LockedTopic::OPENED_KEY)
      server_session.delete(LockedTopic::RETURN_KEY)

      if params[:return_path] == path("/")
        page = page_pressed_on

        if page&.host == request.host
          params[:return_path] = page.path if page.path.start_with?(path("/t/"))
        elsif topic_url
          server_session[LockedTopic::RETURN_KEY] = topic_url if params[:hub] != "1"
          params[:return_path] = topic_url
        end
      end

      super
    end

    private

    def page_pressed_on
      URI.parse(request.referer.to_s)
    rescue URI::Error
      nil
    end
  end
end
