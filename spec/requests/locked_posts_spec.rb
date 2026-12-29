# frozen_string_literal: true

require "rails_helper"

describe "Posts in a category that Category Lockdown locks" do
  before { skip("needs discourse-category-lockdown") if !defined?(::CategoryLockdown) }

  fab!(:members) { Fabricate(:group, name: "locked_posts_members") }
  fab!(:photographer) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:member) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:outsider) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:admin)
  fab!(:category) { Fabricate(:category, name: "Critiques") }
  fab!(:open_category) { Fabricate(:category, name: "Articles") }
  fab!(:tag) { Fabricate(:tag, name: "seaside") }
  fab!(:image) { Fabricate(:image_upload, user: photographer) }
  fab!(:topic) do
    Fabricate(
      :topic,
      title: "Lighthouse before the storm",
      category: category,
      user: photographer,
      tags: [tag],
      image_upload_id: image.id,
      excerpt: "opening quokka words",
    )
  end
  fab!(:first_post) do
    Fabricate(:post, topic: topic, user: photographer, raw: "opening quokka words from the coast")
  end
  fab!(:reply) do
    Fabricate(:post, topic: topic, user: member, raw: "the critique says numbat about the sky")
  end
  fab!(:open_topic) { Fabricate(:topic, title: "An article for everyone", category: open_category) }
  fab!(:open_post) do
    Fabricate(:post, topic: open_topic, user: member, raw: "public wallaby words for everyone")
  end

  let(:locked_words) { /quokka|numbat/ }
  let(:browser) do
    { "User-Agent" => "Mozilla/5.0 (X11; Linux x86_64) Chrome/143.0.0.0 Safari/537.36" }
  end
  let(:search_engine) do
    { "User-Agent" => "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)" }
  end

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.category_lockdown_enabled = true
    SiteSetting.category_lockdown_allow_crawlers = true
    category.custom_fields["lockdown_enabled"] = "true"
    category.custom_fields["lockdown_allowed_groups"] = members.name
    category.save_custom_fields
    [photographer, member].each { |user| members.add(user) }
    photographer.user_stat.update!(post_count: 1) # shows the profile to guests
    [open_category, category].each(&:reload)
    SearchIndexer.enable
    [first_post, reply, open_post].each { |post| SearchIndexer.index(post, force: true) }
    UserActionManager.enable
    [first_post, reply, open_post].each { |post| UserActionManager.post_created(post) }
    UserActionManager.topic_created(topic)
  end

  # Each visitor asks in the way that a signed-in browser does.
  def answer_to(user, path, headers: browser)
    user ? sign_in(user) : sign_out
    get path, headers: headers
    response.body
  end

  def sign_out
    delete "/session/#{@signed_in}" if @signed_in
    @signed_in = nil
  end

  def sign_in(user)
    super
    @signed_in = user.username
  end

  def self.it_keeps_the_words(name, titles: true, &path)
    it "keeps the words out of #{name} for a guest and an outsider" do
      [nil, outsider].each do |person|
        body = answer_to(person, instance_exec(&path))
        expect(response.status).to eq(200)
        expect(body).not_to match(locked_words)
        expect(body).to include("Lighthouse before the storm") if titles
      end
    end

    it "leaves the words in #{name} for a member and an admin" do
      [member, admin].each do |person|
        expect(answer_to(person, instance_exec(&path))).to match(locked_words)
      end
    end
  end

  it_keeps_the_words("the latest posts", titles: false) { "/posts.json" }
  it_keeps_the_words("the feed of latest posts", titles: false) { "/posts.rss" }
  it_keeps_the_words("the feed of latest topics") { "/latest.rss" }
  it_keeps_the_words("the category's feed") { "#{category.url}.rss" }
  it_keeps_the_words("a tag's feed") { "#{tag.url}.rss" }
  it_keeps_the_words("a member's topics feed") { "/u/#{photographer.username}/activity/topics.rss" }
  it_keeps_the_words("a group's posts", titles: false) { "/groups/#{members.name}/posts.json" }
  it_keeps_the_words("a group's feed", titles: false) { "/groups/#{members.name}/posts.rss" }
  it_keeps_the_words("a member's activity") do
    "/user_actions.json?username=#{member.username}&filter=5"
  end
  it_keeps_the_words("the lists for programs") { "/latest.md" }
  it_keeps_the_words("a category's list for programs") { "#{category.url}.md" }
  it_keeps_the_words("search by title") { "/search.json?q=lighthouse" }

  it "still finds every class that it extends" do
    names = DiscourseNpnSubmissions::LockedPostsExtension::TARGETS.keys
    expect(names.reject(&:safe_constantize)).to eq([])
  end

  it "answers for the excerpts of a topic as the topic page does" do
    path = "/t/#{topic.id}/excerpts.json?post_ids[]=#{reply.id}"
    [nil, outsider].each do |person|
      expect(answer_to(person, path)).not_to match(locked_words)
      expect(response.status).to eq(402)
    end
    expect(answer_to(member, path)).to match(locked_words)
  end

  it "keeps the words out of a member's reactions" do
    skip("needs discourse-reactions") if !defined?(::DiscourseReactions)
    SiteSetting.discourse_reactions_enabled = true
    SiteSetting.discourse_reactions_enabled_reactions = "heart|clap"
    DiscourseReactions::ReactionManager.new(
      reaction_value: "clap",
      user: photographer,
      post: reply,
    ).toggle!
    path = "/discourse-reactions/posts/reactions.json?username=#{photographer.username}"
    expect(answer_to(outsider, path)).to include("Lighthouse")
    expect(response.body).not_to match(locked_words)
    expect(answer_to(member, path)).to match(locked_words)
  end

  it "doesn't answer whether a word is in a locked post" do
    %w[/latest.json?search= /filter.json?q= /search.json?q=%23 /search.json?q=%22%23].each do |path|
      %w[numbat quokka quok].each do |word|
        [nil, outsider].each do |person|
          expect(answer_to(person, path + word)).not_to include("Lighthouse")
          expect(response.status).to eq(200)
        end
      end
      expect(answer_to(member, path + "quokka")).to include("Lighthouse")
      expect(answer_to(nil, path + "wallaby")).to include("An article for everyone")
    end
    category.update!(name: "Critiques", slug: "critiques")
    SearchIndexer.index(first_post, force: true)
    path = "/search.json?q=%23quokka:critiques"
    [nil, outsider].each { |person| expect(answer_to(person, path)).not_to include("Lighthouse") }
    expect(answer_to(member, path)).to include("Lighthouse")

    %w[
      /latest.json?search=lighthouse
      /filter.json?q=lighthouse
      /search.json?q=lighthouse%20%23critiques
      /search.json?q=lighthouse%20%233
    ].each { |found| expect(answer_to(nil, found)).to include("Lighthouse") }
  end

  it "still lists the photograph, and the open posts, in the feeds" do
    expect(answer_to(nil, "/latest.rss")).to include(topic.image_url)
    expect(response.body).to include("wallaby")
    expect(answer_to(nil, "/posts.rss")).to include("wallaby")
  end

  it "doesn't answer that question in the AI search either" do
    skip("needs discourse-ai") if !defined?(::DiscourseAi)
    model = Fabricate(:open_ai_embedding_def)
    SiteSetting.discourse_ai_enabled = true
    SiteSetting.ai_embeddings_selected_model = model.id
    SiteSetting.ai_embeddings_enabled = true
    SiteSetting.ai_embeddings_semantic_search_enabled = true
    stub_request(:post, model.url).to_return(
      status: 200,
      body: { data: [{ embedding: [0.1] * model.dimensions }] }.to_json,
    )
    DiscourseAi::Embeddings::Vector.instance.generate_representation_from(topic)

    path = "/discourse-ai/embeddings/semantic-search.json?hyde=false&q=lighthouse"
    [nil, outsider].each do |person|
      expect(answer_to(person, path)).to include("Lighthouse")
      expect(response.body).not_to match(locked_words)
      expect(answer_to(person, "#{path}%20%23quokka")).not_to include("Lighthouse")
    end
    expect(answer_to(member, path)).to match(locked_words)
    expect(answer_to(member, "#{path}%20%23quokka")).to include("Lighthouse")
  end

  it "keeps the words of an event out of the calendar" do
    skip("needs discourse-events") if !defined?(::DiscourseEvents)
    SiteSetting.discourse_events_enabled = true
    SiteSetting.discourse_post_event_enabled = true
    [[reply, "numbat walk"], [open_post, "wallaby walk"]].each do |post, words|
      Fabricate(:event, post: post, original_starts_at: 1.day.from_now, description: words)
    end
    %w[
      /discourse-post-event/events.json?include_details=true
      /discourse-post-event/events.ics
    ].each do |path|
      [nil, outsider].each do |person|
        expect(answer_to(person, path)).to include("wallaby walk")
        expect(response.body).not_to match(locked_words)
      end
      expect(answer_to(member, path)).to include("numbat walk", "wallaby walk")
    end
  end

  it "keeps the forum working if Category Lockdown changes" do
    DiscourseNpnSubmissions::LockedPosts::CategoryStub
      .any_instance
      .stubs(:category)
      .raises(NoMethodError)
    Discourse.expects(:warn_exception).at_least_once
    %w[/latest.rss /posts.rss /search.json?q=lighthouse].each do |path|
      [nil, outsider].each do |person|
        expect(answer_to(person, path)).not_to match(locked_words)
        expect(response.status).to eq(200)
      end
    end
    expect(answer_to(member, "/search.json?q=lighthouse")).to include("Lighthouse")
    expect(answer_to(admin, "/posts.json")).to match(locked_words)
  end

  it "doesn't find a locked topic by its words" do
    ["numbat", "quokka", "%22the critique says%22", "numbat topic:#{topic.id}"].each do |query|
      [nil, outsider].each do |person|
        expect(answer_to(person, "/search.json?q=#{query}")).not_to include("Lighthouse")
      end
    end
    expect(answer_to(member, "/search.json?q=numbat")).to include("Lighthouse")
    expect(answer_to(nil, "/search.json?q=wallaby")).to include("wallaby")
  end

  it "finds a locked topic by category, tag and photographer, without its words" do
    ["%23critiques", "%23seaside", "@#{photographer.username}"].each do |query|
      body = answer_to(nil, "/search.json?q=#{query} order:latest")
      expect(body).to include("Lighthouse")
      expect(body).not_to match(locked_words)
    end
  end

  it "keeps the opening lines of similar topics for members" do
    SiteSetting.minimum_topics_similar = 0
    [topic, open_topic].each { |t| SearchIndexer.index(t, force: true) }
    path =
      "/topics/similar_to.json?title=Lighthouse before the storm&raw=opening words from the coast"
    [nil, outsider].each do |person|
      body = answer_to(person, path)
      expect(body).to include("Lighthouse")
      expect(body).not_to match(locked_words)
    end
    expect(answer_to(member, path)).to match(locked_words)

    path = "/topics/similar_to.json?title=ighthouse efore he torm&raw="
    word = first_post.raw[locked_words]
    expect(answer_to(member, path + word)).to include("Lighthouse")
    expect(answer_to(nil, path + word)).not_to include("Lighthouse")
  end

  it "keeps the opening lines out of topic lists" do
    topic.update_columns(pinned_at: 1.hour.ago, pinned_globally: true)
    [nil, outsider].each do |person|
      body = answer_to(person, "/latest.json")
      expect(body).to include("Lighthouse", "image_url")
      expect(body).not_to match(locked_words)
    end
    expect(answer_to(member, "/latest.json")).to match(locked_words)
  end

  describe "the topic page" do
    let(:page) { topic.relative_url }

    it "lets a search engine in, and nobody who only asks for its layout" do
      expect(answer_to(nil, page, headers: search_engine)).to include("numbat")

      ["#{page}/print", "#{page}?print=1", "#{page}?_escaped_fragment_="].each do |path|
        expect(answer_to(nil, path)).not_to match(locked_words)
        expect(response.status).to eq(302)
      end
      old_browser = { "User-Agent" => "Mozilla/4.0 (compatible; MSIE 8.0; Windows NT 6.1)" }
      expect(answer_to(nil, page, headers: old_browser)).not_to match(locked_words)
    end

    it "still prints for a member" do
      expect(answer_to(member, "#{page}/print")).to include("numbat")
    end

    it "doesn't let the visitor after a search engine in" do
      [
        "#{page}.rss",
        "/t/#{topic.id}/posts.json",
        "/embed/comments?topic_id=#{topic.id}",
      ].each do |path|
        answer_to(nil, page, headers: search_engine)
        expect(answer_to(nil, path)).not_to match(locked_words)
      end
    end
  end

  describe "a link's preview box" do
    let(:link) { "#{Discourse.base_url}#{topic.relative_url}/#{reply.post_number}" }

    def box(user, page)
      Oneboxer.preview(
        link,
        invalidate_oneboxes: true,
        user_id: user.id,
        category_id: page.category_id,
        topic_id: page.id,
      )
    end

    it "has the words only on a page that guests can't read" do
      other_locked_topic = Fabricate(:topic, category: category, user: member)

      expect(box(member, open_topic)).to include("Lighthouse")
      expect(box(member, open_topic)).not_to match(locked_words)
      expect(box(outsider, other_locked_topic)).not_to match(locked_words)
      expect(box(member, other_locked_topic)).to match(locked_words)
      signed_in_only = Fabricate(:private_category, group: Group[:trust_level_0])
      expect(box(member, Fabricate(:topic, category: signed_in_only))).not_to match(locked_words)
      message = Fabricate(:private_message_topic, user: member)
      expect(box(member, message)).to match(locked_words)
    end
  end

  describe "the summary email" do
    before do
      SiteSetting.editing_grace_period = 0
      reply.update_columns(score: 500, created_at: 2.hours.ago)
      topic.update_columns(created_at: 3.hours.ago)
      open_topic.update_columns(created_at: 3.hours.ago)
      User.update_all(trust_level: 1)
    end

    def email_to(user)
      message = UserNotifications.digest(user, since: 2.days.ago)
      message.html_part.body.to_s + message.text_part.body.to_s
    end

    it "keeps the words for members, and the titles for everyone" do
      expect(email_to(outsider)).to include("Lighthouse before the storm", "wallaby")
      expect(email_to(outsider)).not_to match(locked_words)
      expect(email_to(photographer)).to match(/quokka/)
      expect(email_to(photographer)).to match(/numbat/)
      expect(first_post.reload.cooked).to include("quokka")
    end
  end

  it "answers as Discourse does once the setting is off" do
    SiteSetting.npn_submissions_guard_locked_posts = false
    expect(answer_to(nil, "/posts.json")).to match(locked_words)
    expect(answer_to(nil, "/latest.rss")).to match(locked_words)
  end
end
