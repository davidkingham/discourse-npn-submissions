# frozen_string_literal: true

require "rails_helper"

describe "Topics that the Private Topics plugin keeps for their readers" do
  before { skip("needs discourse-private-topics") if !defined?(::DiscoursePrivateTopics) }

  fab!(:helpers) { Fabricate(:group, name: "helpers") }
  fab!(:asker) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:helper) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:member) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:admin) { Fabricate(:admin, refresh_auto_groups: true) }
  fab!(:parent) { Fabricate(:category, name: "Community") }
  fab!(:category) { Fabricate(:category, name: "Questions", parent_category: parent) }
  fab!(:open_category) { Fabricate(:category, name: "Articles") }
  fab!(:topic) do
    Fabricate(:topic, title: "Lantern beside the harbor", category: category, user: asker)
  end
  fab!(:first_post) do
    Fabricate(:post, topic: topic, user: asker, raw: "opening quokka words from the coast")
  end
  fab!(:reply) do
    Fabricate(:post, topic: topic, user: helper, raw: "numbat words from a helper about it")
  end
  fab!(:admin_reply) do
    Fabricate(:post, topic: topic, user: admin, raw: "bilby words from an admin about it")
  end
  fab!(:open_topic) do
    Fabricate(:topic, title: "Article for everyone to read", category: open_category, user: helper)
  end
  fab!(:open_post) do
    Fabricate(
      :post,
      topic: open_topic,
      user: helper,
      raw: "wallaby words, see http://test.localhost/t/#{topic.id}",
    )
  end

  let(:private_words) { /quokka|numbat|bilby|Lantern beside|lantern-beside/ }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.private_topics_enabled = true
    category.custom_fields["private_topics_enabled"] = "t"
    category.custom_fields["private_topics_allowed_groups"] = helpers.id.to_s
    category.save_custom_fields
    helpers.add(helper)
    [parent, category, open_category].each(&:reload)

    SearchIndexer.enable
    UserActionManager.enable
    [first_post, reply, admin_reply, open_post].each do |post|
      SearchIndexer.index(post, force: true)
      UserActionManager.post_created(post)
    end
    UserActionManager.topic_created(topic)
    [asker, helper, admin].each { |user| user.user_stat.update!(post_count: 1) }
  end

  def answer_to(user, path)
    @signed_in ? delete("/session/#{@signed_in}") : nil
    @signed_in = user&.username
    sign_in(user) if user
    get path
    expect(response.status).to eq(200)
    response.body
  end

  # `asker: false` where the Private Topics plugin itself leaves something out for
  # the person who started the topic.
  def self.it_follows_the_rule(name, asker: true, &path)
    it "leaves the topic out of #{name} for a guest and another member" do
      [nil, member].each do |person|
        expect(answer_to(person, instance_exec(&path))).not_to match(private_words)
      end
    end

    it "keeps the topic in #{name} for its readers" do
      [*(self.asker if asker), helper, admin].each do |person|
        expect(answer_to(person, instance_exec(&path))).to match(private_words)
      end
    end
  end

  it_follows_the_rule("a group's posts") { "/groups/helpers/posts.json" }
  it_follows_the_rule("a group's feed") { "/groups/helpers/posts.rss" }
  it_follows_the_rule("a helper's activity", asker: false) do
    "/user_actions.json?username=#{helper.username}&filter=5"
  end
  it_follows_the_rule("an admin's activity") do
    "/user_actions.json?username=#{admin.username}&filter=5"
  end

  it "follows the rule for search" do
    found = ->(person, word) do
      answer_to(person, "/search.json?q=#{word}")
      response.parsed_body["posts"].map { |post| post["id"] }
    end
    { "quokka" => first_post, "numbat" => reply, "bilby" => admin_reply }.each do |word, post|
      [nil, member].each { |person| expect(found.call(person, word)).to eq([]) }
      [helper, admin].each { |person| expect(found.call(person, word)).to eq([post.id]) }
    end
    expect(found.call(asker, "quokka")).to eq([first_post.id])
    expect(found.call(nil, "wallaby")).to eq([open_post.id])
  end

  it "follows the rule for a group's mentions" do
    GroupMention.create!(post: reply, group: helpers)
    expect(answer_to(member, "/groups/helpers/mentions.json")).not_to match(private_words)
    expect(answer_to(asker, "/groups/helpers/mentions.json")).to match(/numbat/)
  end

  it "follows the rule for the featured topics of the categories page" do
    parent.update!(subcategory_list_style: "rows_with_featured_topics")
    CategoryFeaturedTopic.create!(category: parent, topic: topic)
    CategoryFeaturedTopic.create!(category: open_category, topic: open_topic)
    [nil, member].each do |person|
      expect(answer_to(person, "/categories.json")).not_to match(private_words)
      expect(response.body).to include("Article for everyone")
    end
    expect(answer_to(asker, "/categories.json")).to match(private_words)
  end

  it "follows the rule for the links of an open topic" do
    TopicLink.extract_from(open_post)
    TopicLink.update_all(clicks: 1)
    link = ->(person) do
      answer_to(person, "/t/#{open_topic.id}.json")
      response.parsed_body.dig("details", "links").to_a.map { |row| row["title"] }
    end
    [nil, member].each { |person| expect(link.call(person)).to eq([]) }
    [asker, helper, admin].each { |person| expect(link.call(person)).to eq([topic.title]) }
  end

  it "follows the rule for badges" do
    badge = Fabricate(:badge, show_posts: true, listable: true)
    UserBadge.create!(
      badge: badge,
      user: helper,
      post: reply,
      granted_by: Discourse.system_user,
      granted_at: Time.zone.now,
    )
    path = "/user-badges/#{helper.username}.json"
    [nil, member].each { |person| expect(answer_to(person, path)).not_to match(private_words) }
    expect(answer_to(asker, path)).to match(private_words)
  end

  it "suggests similar topics, also when only a private one is like it" do
    SiteSetting.minimum_topics_similar = 0
    SearchIndexer.index(topic, force: true)
    path = "/topics/similar_to.json?title=Lantern+beside+the+harbor&raw=opening+quokka"
    expect(answer_to(member, path)).not_to match(private_words)
    expect(answer_to(asker, path)).to match(private_words)
  end

  it "leaves the topic out of the site maps" do
    SiteSetting.enable_sitemap = true
    Sitemap.regenerate_sitemaps
    %w[/news.xml /sitemap_recent.xml /sitemap_1.xml].each do |path|
      Rails.cache.clear
      expect(answer_to(nil, path)).not_to match(private_words)
      expect(response.body).to include(open_topic.slug).or include(open_topic.title)
    end
  end

  it "follows the rule whoever the category and the plugin let in" do
    paths = [
      "/groups/helpers/posts.json",
      "/groups/trust_level_0/posts.json",
      "/user_actions.json?username=#{admin.username}&filter=5",
      "/search.json?q=quokka",
      "/search.json?q=bilby",
      "/t/#{open_topic.id}.json",
    ]
    TopicLink.extract_from(open_post)
    TopicLink.update_all(clicks: 1)
    %i[everyone trust_level_0]
      .product([Group::AUTO_GROUPS[:admins].to_s, ""])
      .each do |readers, permitted|
        category.set_permissions(readers => :full)
        category.save!
        SiteSetting.private_topics_permitted_groups = permitted
        paths.each do |path|
          found = answer_to(member, path).gsub(/"term":"[^"]*"/, "")
          expect(found).not_to match(private_words), "#{path}, #{readers}, #{permitted.inspect}"
          expect(answer_to(admin, path)).to match(private_words)
        end
        expect(answer_to(asker, paths.first)).to match(private_words)
      end
  end

  it "lets the topics of permitted groups and uncategorized topics through" do
    SiteSetting.private_topics_permitted_groups = Group::AUTO_GROUPS[:admins].to_s
    welcome = Fabricate(:topic, category: category, user: admin)
    loose = Fabricate(:topic, category: nil)
    guest = Guardian.new
    expect(Topic.secured(guest)).to include(welcome, loose, open_topic)
    expect(Topic.secured(guest)).not_to include(topic)
    expect(Topic.secured).not_to include(topic)
  end

  it "shows an admin what the Private Topics plugin shows them" do
    helpers.remove(admin)
    expect(Topic.secured(Guardian.new(admin))).to include(topic)
    SiteSetting.private_topics_admin_sees_all = false
    expect(Topic.secured(Guardian.new(admin))).not_to include(topic)
  end

  it "answers for many topics as it does for one" do
    guests = [nil, asker, helper, member, admin].map { |user| Guardian.new(user) }
    guests.each do |guardian|
      expect(guardian.can_see_topic_ids(topic_ids: [topic.id]).any?).to eq(
        guardian.can_see_topic?(topic),
      )
    end
  end

  describe "preview boxes" do
    fab!(:other_topic) { Fabricate(:topic, category: category, user: member) }

    def box_in(page)
      Oneboxer.preview(
        "http://test.localhost/t/#{topic.id}",
        user_id: helper.id,
        category_id: page.category_id,
        topic_id: page.id,
        invalidate_oneboxes: true,
      ).to_s
    end

    it "shows a topic only among the topics of the person who started it" do
      own_topic = Fabricate(:topic, category: category, user: asker)
      expect(box_in(own_topic)).to match(private_words)
      expect(box_in(other_topic)).not_to match(private_words)
      expect(box_in(open_topic)).not_to match(private_words)
    end

    it "still shows open topics in a private one" do
      html = Oneboxer.preview(open_topic.url, user_id: helper.id, topic_id: topic.id)
      expect(html).to include("Article for everyone")
    end
  end

  it "sends live messages about the topic to its readers" do
    message =
      MessageBus
        .track_publish("/topic/#{topic.id}") { reply.publish_change_to_clients!(:acted) }
        .first
    expect(message.user_ids).to eq([asker.id])
    expect(message.group_ids).to contain_exactly(helpers.id, Group::AUTO_GROUPS[:admins])

    message =
      MessageBus
        .track_publish("/topic/#{open_topic.id}") { open_post.publish_change_to_clients!(:acted) }
        .first
    expect(message.user_ids).to be_nil
    expect(message.group_ids).to be_nil
  end

  it "tells only its readers who is writing a reply" do
    SiteSetting.presence_enabled = true
    channel = PresenceChannel.new("/discourse-presence/reply/#{topic.id}", use_cache: false)
    expect([asker, helper, admin].map { |user| channel.can_view?(user_id: user.id) }).to all(
      eq(true),
    )
    expect(channel.can_view?(user_id: member.id)).to eq(false)

    channel = PresenceChannel.new("/discourse-presence/reply/#{open_topic.id}", use_cache: false)
    expect(channel.can_view?(user_id: member.id)).to eq(true)
  end

  it "keeps the lists working when the Private Topics plugin can't answer" do
    DiscoursePrivateTopics.stubs(:get_filtered_category_ids).raises(NoMethodError)
    Discourse.expects(:warn_exception).at_least_once
    expect(Topic.secured(Guardian.new(asker))).to include(topic, open_topic)
    expect(Topic.secured(Guardian.new(member))).to include(open_topic)
    expect(Topic.secured(Guardian.new(member))).not_to include(topic)
  end

  it "steps aside when the setting or the Private Topics plugin is off" do
    SiteSetting.npn_submissions_guard_private_topics = false
    expect(Topic.secured(Guardian.new(member))).to include(topic)
    SiteSetting.npn_submissions_guard_private_topics = true
    SiteSetting.private_topics_enabled = false
    expect(Topic.secured(Guardian.new(member))).to include(topic)
  end

  it "still finds every class that it extends" do
    extension = DiscourseNpnSubmissions::PrivateTopicsExtension
    names = extension::TARGETS.keys + extension::CLASS_TARGETS.keys
    expect(names.reject(&:safe_constantize)).to eq([])
  end
end
