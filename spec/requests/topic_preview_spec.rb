# frozen_string_literal: true

require "rails_helper"

describe "What a reader without a membership gets from a locked topic" do
  fab!(:members, :group)
  fab!(:members_only) do
    Fabricate(:category).tap do |category|
      category.custom_fields["lockdown_enabled"] = "true"
      category.custom_fields["lockdown_allowed_groups"] = members.name
      category.custom_fields["redirect_url"] = "https://www.example.com/member-hub/?from=forum"
      category.save!
    end
  end
  fab!(:member) { Fabricate(:user, groups: [members]) }
  fab!(:critic) { Fabricate(:user, groups: [members]) }
  fab!(:other_user, :user)
  fab!(:topic) { Fabricate(:topic, category: members_only, user: member) }
  fab!(:photograph) do
    Fabricate(:post, topic: topic, user: member, raw: "A heron at first light, called heronword")
  end
  fab!(:critique) do
    Fabricate(:post, topic: topic, user: critic, raw: "The hills want dodging, called quokkaword")
  end
  fab!(:second_critique) do
    Fabricate(:post, topic: topic, user: critic, raw: "The crop is right, called numbatword")
  end
  fab!(:open_topic) { Fabricate(:post, raw: "Anyone can read this, called wombatword").topic }

  let(:plain_url) { "https://www.example.com/member-hub/?from=forum" }
  let(:crawler) { { "HTTP_USER_AGENT" => "Googlebot" } }
  let(:opt_out) { DiscourseNpnSubmissions::TopicPreview::OPT_OUT_FIELD }

  before do
    skip "Needs discourse-category-lockdown" if !defined?(::CategoryLockdown)
    SiteSetting.category_lockdown_enabled = true
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_topic_preview_enabled = true
    SiteSetting.npn_submissions_critique_category_id = members_only.id
  end

  def topic_json
    get "#{topic.relative_url}.json"
    expect(response.status).to eq(200)
    response.parsed_body
  end

  def expect_no_critiques
    expect(response.body).not_to include("quokkaword")
    expect(response.body).not_to include("numbatword")
  end

  def opt_out!
    member.custom_fields[opt_out] = true
    member.save_custom_fields
  end

  describe "the topic" do
    it "is the first post alone for a guest" do
      json = topic_json

      expect(json["post_stream"]["posts"].map { |post| post["id"] }).to eq([photograph.id])
      expect(json["post_stream"]["stream"]).to eq([photograph.id])
      expect(json["npn_preview"]["reply_count"]).to eq(2)
      expect(json["npn_preview"]["first_reply_after"]).to be_a(Integer)
      expect_no_critiques
    end

    it "doesn't count the photographer's own answers as critiques" do
      freeze_time(topic.created_at + 10.minutes)
      Fabricate(:post, topic: topic, user: member, raw: "Thank you both, I'll try that")
      critique.update_columns(created_at: topic.created_at + 3.hours)
      second_critique.update_columns(created_at: topic.created_at + 5.hours)

      expect(topic_json["npn_preview"]).to eq(
        "reply_count" => 2,
        "first_reply_after" => 3.hours.to_i,
      )
    end

    it "is the first post alone for a signed-in reader without a membership" do
      sign_in(other_user)

      expect(topic_json["post_stream"]["stream"]).to eq([photograph.id])
      expect_no_critiques
    end

    it "takes no reply from a reader without a membership" do
      sign_in(other_user)
      expect(topic_json["details"]).not_to have_key("can_create_post")

      post "/posts.json", params: { raw: "A reply from outside the group", topic_id: topic.id }
      expect(response.status).to eq(403).or eq(422)
      expect(topic.posts.count).to eq(3)

      post "/posts.json", params: { raw: "A reply to an open topic", topic_id: open_topic.id }
      expect(response.status).to eq(200)
    end

    it "leaves a moderator who isn't a member the edits they could make" do
      guardian = Guardian.new(Fabricate(:moderator))

      expect(guardian.can_edit_post?(photograph)).to eq(true)
      expect(guardian.can_edit_topic?(topic)).to eq(true)
    end

    it "takes replies from a member" do
      sign_in(critic)
      expect(topic_json["details"]["can_create_post"]).to eq(true)

      post "/posts.json", params: { raw: "One more thought on the sky", topic_id: topic.id }
      expect(response.status).to eq(200)
    end

    it "doesn't say who wrote in it, and how often" do
      participants = -> do
        topic_json["details"].fetch("participants", []).map { |user| user["id"] }
      end
      expect(participants.call).to eq([])

      sign_in(member)
      expect(participants.call).to contain_exactly(member.id, critic.id)
    end

    it "is whole for a member" do
      sign_in(critic)
      json = topic_json

      expect(json["post_stream"]["stream"]).to eq([photograph.id, critique.id, second_critique.id])
      expect(json).not_to have_key("npn_preview")
    end

    it "leaves the critiques out of the page" do
      get topic.relative_url

      expect(response.status).to eq(200)
      expect_no_critiques
    end

    it "leaves the critiques out of the page a search engine gets" do
      [true, false].each do |allowed|
        SiteSetting.category_lockdown_allow_crawlers = allowed
        get topic.relative_url, headers: crawler

        expect(response.status).to eq(200)
        expect(response.body).to include("heronword")
        expect(response.body).to include("2 critiques from NPN members")
        expect_no_critiques
      end
    end

    it "leaves the critiques out of the print page, the feed and the embed" do
      [
        "#{topic.relative_url}/print",
        "#{topic.relative_url}?print=true",
        "#{topic.relative_url}.rss",
        "/embed/comments?topic_id=#{topic.id}",
      ].each do |path|
        get path

        expect_no_critiques
      end
    end

    it "offers the trial on the print page to guests alone" do
      SiteSetting.npn_submissions_trial_url = "https://members.example.com/checkout"

      get "#{topic.relative_url}/print"
      expect(response.body).to include('<a href="https://members.example.com/checkout">')

      sign_in(other_user)
      get "#{topic.relative_url}/print"
      expect(response.body).to include("2 critiques from NPN members")
      expect(response.body).not_to include('<a href="https://members.example.com/checkout">')
    end

    it "doesn't hand out a critique asked for by its id or number" do
      get "/t/#{topic.id}/posts.json", params: { post_ids: [critique.id] }
      expect_no_critiques

      get "#{topic.relative_url}/2.json"
      expect_no_critiques

      get "/posts/#{critique.id}.json"
      expect_no_critiques
    end

    it "doesn't take a mark left by an earlier request for a search engine" do
      SiteSetting.category_lockdown_allow_crawlers = true
      ::RequestStore.store[:is_crawler] = true

      get "/t/#{topic.id}/posts.json", params: { post_ids: [critique.id] }

      expect_no_critiques
    end
  end

  describe "a topic that keeps the answer it had" do
    let(:url_with_topic) { "#{plain_url}&topic=#{topic.id}" }

    def expect_sent_away(url = plain_url)
      get "#{topic.relative_url}.json"

      expect(response.status).to eq(402)
      expect(response.parsed_body["redirect_url"]).to eq(url)
    end

    it "is one that guests can't find in the lists" do
      topic.update!(visible: false)

      expect_sent_away
    end

    it "is one whose photograph is blurred" do
      photograph.update_columns(cooked: <<~HTML)
        <div class="spoiler"><p><img src="/images/a.png"></p></div>
      HTML

      expect_sent_away
    end

    it "is one whose author opted out" do
      opt_out!

      expect_sent_away
    end

    it "is one whose author opted out, for a search engine too" do
      opt_out!
      SiteSetting.category_lockdown_allow_crawlers = true

      get topic.relative_url, headers: crawler

      expect(response).to redirect_to(plain_url)
    end

    it "is one in a locked category that isn't for critiques or projects" do
      SiteSetting.npn_submissions_critique_category_id = open_topic.category_id

      expect_sent_away(url_with_topic)

      [true, false].each do |allowed|
        SiteSetting.category_lockdown_allow_crawlers = allowed
        get topic.relative_url, headers: crawler
        expect(response).to redirect_to(url_with_topic)
      end
    end

    it "isn't one in the category for projects" do
      SiteSetting.npn_submissions_critique_category_id = ""
      SiteSetting.npn_submissions_project_category_id = members_only.id

      expect(topic_json["post_stream"]["stream"]).to eq([photograph.id])
    end

    it "is every locked topic while no category is set" do
      SiteSetting.npn_submissions_critique_category_id = ""

      expect_sent_away(url_with_topic)
    end

    it "is every locked topic while previews are off" do
      SiteSetting.npn_submissions_topic_preview_enabled = false

      get "#{topic.relative_url}.json"

      expect(response.status).to eq(402)
    end
  end

  describe "search engines" do
    it "may index a preview" do
      get topic.relative_url, headers: crawler

      expect(response.body).not_to include('<meta name="robots" content="noindex">')
    end

    it "are asked not to when the setting is off" do
      SiteSetting.npn_submissions_topic_preview_search_engines = false

      get topic.relative_url, headers: crawler
      expect(response.body).to include('<meta name="robots" content="noindex">')

      get open_topic.relative_url, headers: crawler
      expect(response.body).not_to include('<meta name="robots" content="noindex">')
    end
  end

  describe "the latest posts" do
    def latest_post_ids
      get "/posts.json"
      expect(response.status).to eq(200)
      response.parsed_body["latest_posts"].map { |post| post["id"] }
    end

    it "leave the critiques out for a guest" do
      ids = latest_post_ids

      expect(ids).to include(photograph.id, open_topic.first_post.id)
      expect(ids).not_to include(critique.id, second_critique.id)

      get "/posts.rss"
      expect_no_critiques
    end

    it "leave the critiques out for a signed-in reader without a membership" do
      sign_in(other_user)

      expect(latest_post_ids).not_to include(critique.id)
    end

    it "have them for a member" do
      sign_in(member)

      expect(latest_post_ids).to include(photograph.id, critique.id, second_critique.id)
    end

    it "leave out the first post too when its author opted out" do
      opt_out!

      expect(latest_post_ids).not_to include(photograph.id)
    end

    it "are as they were while previews are off" do
      SiteSetting.npn_submissions_topic_preview_enabled = false
      ids = DiscourseNpnSubmissions::TopicPreview.locked_category_ids(Guardian.new)

      expect(ids).to eq([])
    end
  end

  describe "search" do
    before do
      SearchIndexer.enable
      [photograph, critique, second_critique].each { |post| SearchIndexer.index(post, force: true) }
    end

    def found(term, user = nil)
      Search.execute(term, guardian: Guardian.new(user)).posts.map(&:id)
    end

    it "doesn't find a critique for a guest" do
      expect(found("quokkaword")).to eq([])
      expect(found("heronword")).to eq([photograph.id])
    end

    it "finds it for a member" do
      expect(found("quokkaword", member)).to eq([critique.id])
    end

    it "finds every message of a reader without a membership" do
      opt_out!
      message = Fabricate(:private_message_topic, user: member, recipient: other_user)
      { "echidnaword" => member, "bandicootword" => other_user }.each do |word, writer|
        post = Fabricate(:post, topic: message, user: writer, raw: "A letter about the #{word}")
        SearchIndexer.index(post, force: true)

        expect(found("#{word} in:messages", other_user)).to eq([post.id])
      end
    end

    it "doesn't find the first post when its author opted out" do
      opt_out!

      expect(found("heronword")).to eq([])
      expect(found("heronword", critic)).to eq([photograph.id])
    end
  end

  describe "the topic lists" do
    def listed_topic_ids
      get "/latest.json"
      expect(response.status).to eq(200)
      response.parsed_body["topic_list"]["topics"].map { |listed| listed["id"] }
    end

    it "have the topic for a guest" do
      expect(listed_topic_ids).to include(topic.id)
    end

    it "leave it out when its author opted out" do
      opt_out!

      expect(listed_topic_ids).not_to include(topic.id)
      expect(listed_topic_ids).to include(open_topic.id)
    end

    it "keep it for members when its author opted out" do
      opt_out!
      sign_in(critic)

      expect(listed_topic_ids).to include(topic.id)
    end
  end

  describe "other places that name topics" do
    let(:title) { "Otterword at the bend of the river" }

    before do
      topic.update!(title:)
      members_only.update!(num_featured_topics: 3)
      CategoryFeaturedTopic.feature_topics
      SiteSetting.enable_sitemap = true
      SiteSetting.minimum_topics_similar = 0
      SearchIndexer.enable
      SearchIndexer.index(topic, force: true)
      Discourse.cache.clear
    end

    def answers(from = nil)
      sign_in(from) if from
      {
        "/no-such-page" => 404,
        "/categories.json" => 200,
        "/sitemap_recent.xml" => 200,
        "/news.xml" => 200,
        "/topics/similar_to.json?title=#{CGI.escape(title)}&raw=otterword" => 200,
      }.to_h do |address, status|
        get address
        expect(response.status).to eq(status)
        [address, response.body.match?(/otterword/i)]
      end
    end

    it "have the topic for a guest" do
      expect(answers.values).to all(eq(true))
    end

    it "leave it out when its author opted out" do
      opt_out!

      expect(answers.values).to all(eq(false))
    end

    it "leave it out for a signed-in reader without a membership too" do
      opt_out!

      expect(answers(other_user).values).to all(eq(false))
    end

    it "keep it for members, but not where all readers get the same list" do
      opt_out!

      expect(answers(critic).select { |_, named| named }.keys).to contain_exactly(
        "/categories.json",
        a_string_starting_with("/topics/similar_to.json"),
      )
    end

    it "are as they were while previews are off" do
      SiteSetting.npn_submissions_topic_preview_enabled = false
      opt_out!

      expect(answers.values).to all(eq(true))
    end
  end

  describe "the member's choice" do
    it "is theirs to save" do
      sign_in(member)

      put "/u/#{member.username}.json", params: { custom_fields: { opt_out => true } }
      expect(response.status).to eq(200)
      expect(DiscourseNpnSubmissions::TopicPreview.opted_out?(member.id)).to eq(true)

      put "/u/#{member.username}.json", params: { custom_fields: { opt_out => false } }
      expect(DiscourseNpnSubmissions::TopicPreview.opted_out?(member.id)).to eq(false)
    end

    it "is told to them and to nobody else" do
      opt_out!

      sign_in(member)
      get "/u/#{member.username}.json"
      expect(response.parsed_body["user"]["npn_hide_from_visitors"]).to eq(true)

      sign_in(critic)
      get "/u/#{member.username}.json"
      expect(response.parsed_body["user"]).not_to have_key("npn_hide_from_visitors")
    end
  end
end
