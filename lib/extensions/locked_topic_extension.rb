# frozen_string_literal: true

module DiscourseNpnSubmissions
  # Category Lockdown sends a reader without access to the redirect address of the topic's category,
  # which says nothing about the topic. An address with `from=forum` leads to a page that can name
  # it, so this adds the topic's number: ?from=forum&topic=123. That page asks this forum about the
  # number as a guest and shows what the public topic lists show.
  #
  # Only a topic that guests can find in those lists gets a number. For any other one the address
  # stays as it is.
  class LockedTopic < ::CategoryLockdown::NoAccessLocked
    attr_reader :topic, :redirect_url

    def initialize(topic, redirect_url)
      super()
      @topic = topic
      @redirect_url = redirect_url
    end

    # nil when Category Lockdown's own answer should stand. That includes any error here.
    def self.for(topic)
      return if !SiteSetting.npn_submissions_enabled

      url =
        topic.category.custom_fields["redirect_url"] || SiteSetting.category_lockdown_redirect_url
      uri = URI.parse(url)
      return if URI.decode_www_form(uri.query.to_s).exclude?(%w[from forum])
      return if !listed_for_guests?(topic)

      uri.query += "&topic=#{topic.id}"
      new(topic, uri.to_s)
    rescue StandardError => e
      Discourse.warn_exception(e, message: "Couldn't add topic #{topic.id} to its redirect address")
      nil
    end

    # The same question as /latest.json?topic_ids=123, asked as a guest. A topic with a blurred
    # photograph counts as not listed.
    def self.listed_for_guests?(topic)
      no_definitions = !SiteSetting.show_category_definitions_in_topic_lists

      TopicQuery.new(nil, topic_ids: [topic.id], no_definitions:).latest_results.exists? &&
        Nokogiri::HTML5.fragment(topic.first_post&.cooked).at_css(".spoiler img").nil?
    end
    private_class_method :listed_for_guests?
  end

  module LockedTopicExtension
    def check_and_raise_exceptions(skip_staff_action)
      super
    rescue ::CategoryLockdown::NoAccessLocked
      # Category Lockdown sets this mark when it shows a topic.
      raise if ::RequestStore.store[:is_crawler]
      raise LockedTopic.for(@topic) || $!
    end
  end
end
