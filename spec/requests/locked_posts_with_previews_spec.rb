# frozen_string_literal: true

require "rails_helper"

# TopicPreview gives a reader without a membership the first post on the topic page, in the latest
# posts and in search. LockedPosts and VisitorPhotographs keep the rest as it is without previews.
describe "Previews of topics in a category that Category Lockdown locks" do
  before { skip("needs discourse-category-lockdown") if !defined?(::CategoryLockdown) }

  fab!(:members) { Fabricate(:group, name: "preview_members") }
  fab!(:photographer) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:critic) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:outsider) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:category) { Fabricate(:category, name: "Critiques") }

  let(:files) { "//images.example.net" }
  let(:photograph) { make_photograph([[400, 267], [800, 533], [1200, 800], [2400, 1600]]) }
  let(:raw) do
    "My quokka words\n\n![photo|690x460](#{photograph.short_url})\n\nhttps:#{photograph.url}"
  end
  let!(:topic) do
    Fabricate(
      :topic,
      title: "Lighthouse before the storm",
      category: category,
      user: photographer,
      image_upload_id: photograph.id,
      excerpt: "My quokka words",
    )
  end
  let!(:first_post) do
    Fabricate(:post, topic: topic, user: photographer, raw: raw).tap do |post|
      post.update_columns(image_upload_id: photograph.id, cooked: <<~HTML)
        <p>My quokka words</p>
        <div class="lightbox-wrapper"><a class="lightbox" href="#{photograph.url}" data-download-href="/uploads/short-url/#{photograph.base62_sha1}.jpeg?dl=1"><img src="#{photograph.optimized_images.first.url}" data-base62-sha1="#{photograph.base62_sha1}" srcset="#{photograph.optimized_images.last.url} 2x"></a></div>
      HTML
    end
  end
  let!(:reply) do
    Fabricate(
      :post,
      topic: topic,
      user: critic,
      raw: "The numbat critique, see https://example.org/numbat-page",
    )
  end

  let(:guest) { nil }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_topic_preview_enabled = true
    SiteSetting.npn_submissions_critique_category_id = category.id
    SiteSetting.category_lockdown_enabled = true
    SiteSetting.category_lockdown_allow_crawlers = true
    category.custom_fields["lockdown_enabled"] = "true"
    category.custom_fields["lockdown_allowed_groups"] = members.name
    category.save_custom_fields
    [photographer, critic].each { |user| members.add(user) }
    photographer.user_stat.update!(post_count: 1)
    TopicLink.extract_from(reply)
    TopicLink.where(post_id: reply.id).update_all(clicks: 3)
    SearchIndexer.enable
    [first_post, reply].each { |post| SearchIndexer.index(post, force: true) }
    UserActionManager.enable
    [first_post, reply].each { |post| UserActionManager.post_created(post) }
    UserActionManager.topic_created(topic)
  end

  def make_photograph(copies)
    Fabricate(:upload, width: 3600, height: 2400).tap do |upload|
      upload.update_columns(url: "#{files}/original/3X/a/b/#{upload.sha1}.jpeg")
      copies.each do |width, height|
        Fabricate(
          :optimized_image,
          upload: upload,
          width: width,
          height: height,
          url: "#{files}/optimized/3X/a/b/#{upload.sha1}_2_#{width}x#{height}.jpeg",
        )
      end
    end
  end

  def answer_to(user, path, headers: {})
    delete "/session/#{@signed_in}" if @signed_in
    @signed_in = user&.username
    sign_in(user) if user
    get path, headers: headers
    response.body
  end

  def names_original?(text)
    text.match?(%r{/original/[^"\s]*#{photograph.sha1}}) || text.include?(photograph.base62_sha1)
  end

  def widest_copy(text)
    text.scan(/#{photograph.sha1}_\d+_(\d+)x/).flatten.map(&:to_i).max
  end

  def opt_out!
    photographer.custom_fields[DiscourseNpnSubmissions::TopicPreview::OPT_OUT_FIELD] = true
    photographer.save_custom_fields
  end

  let(:preview_paths) do
    [
      "#{topic.relative_url}.json?include_raw=true",
      topic.relative_url,
      "#{topic.relative_url}.md",
      "#{topic.relative_url}.rss",
      "/t/#{topic.id}/posts.json?post_ids[]=#{first_post.id}&include_raw=true",
      "/posts.json",
      "/posts.rss",
    ]
  end

  it "shows the first post with the photograph in copies of at most 1200 pixels" do
    preview_paths.each do |path|
      [guest, outsider].each do |person|
        body = answer_to(person, path)
        expect(response.status).to eq(200), path
        expect(body).to include("quokka"), path
        expect(body).not_to include("numbat"), path
        expect(names_original?(body)).to eq(false), path
        expect(widest_copy(body).to_i).to be <= 1200, path
      end
    end
    expect(widest_copy(answer_to(guest, "#{topic.relative_url}.json"))).to eq(1200)
    expect(first_post.reload).to have_attributes(raw: raw, cooked: include(photograph.url))
  end

  it "gives a search engine the same" do
    page = answer_to(guest, topic.relative_url, headers: { "HTTP_USER_AGENT" => "Googlebot/2.1" })
    expect(page).to include("quokka")
    expect(page).not_to include("numbat")
    expect(names_original?(page)).to eq(false)
    expect(widest_copy(page)).to eq(1200)
  end

  it "changes nothing for members" do
    preview_paths
      .first(2)
      .each do |path|
        body = answer_to(critic, path)
        expect(body).to include("quokka", "numbat")
        expect(names_original?(body)).to eq(true)
      end
    expect(answer_to(critic, "/posts.json")).to include("quokka", "numbat", photograph.url)
  end

  it "leaves the first post out of every other place" do
    topic.update_columns(pinned_at: 1.hour.ago, pinned_globally: true)
    [
      "/latest.json",
      "/latest.rss",
      "/latest.md",
      "#{category.url}.rss",
      "/groups/#{members.name}/posts.json",
      "/user_actions.json?username=#{photographer.username}&filter=4",
    ].each do |path|
      [guest, outsider].each do |person|
        expect(answer_to(person, path)).not_to match(/quokka|numbat/)
        expect(response.status).to eq(200), path
      end
      expect(answer_to(critic, path)).to match(/quokka/), path
    end
    %w[/latest.json?search=quokka /filter.json?q=quokka /filter.json?q=numbat].each do |path|
      expect(answer_to(guest, path)).not_to include("Lighthouse")
    end
    box =
      Oneboxer.preview(
        topic.url,
        invalidate_oneboxes: true,
        user_id: critic.id,
        category_id: Fabricate(:category).id,
      )
    expect(box).to include("Lighthouse")
    expect(box).not_to include("quokka")
  end

  it "finds and shows the first post in search, and never a critique" do
    [guest, outsider].each do |person|
      expect(answer_to(person, "/search.json?q=quokka")).to include("Lighthouse", "My quokka")
      expect(names_original?(response.body)).to eq(false)
      expect(answer_to(person, "/search.json?q=lighthouse")).to include("Lighthouse", "My quokka")
      ["numbat", "numbat topic:#{topic.id}", "%23numbat"].each do |query|
        expect(answer_to(person, "/search.json?q=#{query}")).not_to include("Lighthouse")
      end
    end
  end

  it "keeps a topic without a preview as it is while previews are off" do
    no_preview = -> do
      %w[/posts.json /posts.rss /search.json?q=quokka /search.json?q=lighthouse].each do |path|
        [guest, outsider].each do |person|
          expect(answer_to(person, path)).not_to include("My quokka"), path
        end
      end
      expect(answer_to(guest, "#{topic.relative_url}.json")).not_to include("quokka")
      expect(response.status).to eq(402)
    end

    saved = first_post.cooked
    first_post.update_columns(cooked: %(<div class="spoiler">#{saved}</div>))
    no_preview.call
    expect(answer_to(guest, "/search.json?q=lighthouse")).to include("Lighthouse")

    first_post.update_columns(cooked: saved)
    expect(answer_to(guest, "/posts.json")).to include("quokka")

    SiteSetting.npn_submissions_critique_category_id = Fabricate(:category).id
    no_preview.call
    expect(answer_to(guest, "/search.json?q=lighthouse")).to include("Lighthouse")

    SiteSetting.npn_submissions_critique_category_id = category.id
    expect(answer_to(guest, "/posts.json")).to include("quokka")
    opt_out!
    no_preview.call
    expect(answer_to(guest, "/search.json?q=lighthouse")).not_to include("Lighthouse")
  end

  it "doesn't give a preview to an account of a topic that guests can't list" do
    category.set_permissions(trust_level_0: :readonly)
    category.save!
    ["/posts.json", "/search.json?q=quokka", "#{topic.relative_url}.json"].each do |path|
      expect(answer_to(outsider, path)).not_to include("My quokka"), path
    end
  end

  it "leaves the links in the critiques out of the preview" do
    links = ->(person) do
      JSON.parse(answer_to(person, "#{topic.relative_url}.json")).dig("details", "links").to_a
    end
    expect(links.call(guest)).to eq([])
    expect(links.call(critic).map { |link| link["url"] }).to include(
      "https://example.org/numbat-page",
    )
  end

  it "has no nested view" do
    SiteSetting.nested_replies_enabled = true
    SiteSetting.nested_replies_default = true
    [
      "/n/#{topic.slug}/#{topic.id}.json",
      "/n/#{topic.slug}/#{topic.id}/children/1.json",
      "/n/#{topic.slug}/#{topic.id}/2.json",
      topic.relative_url,
      "#{topic.relative_url}.json?nested_view=true",
    ].each { |path| expect(answer_to(guest, path)).not_to include("numbat"), path }
    expect(answer_to(critic, "/n/#{topic.slug}/#{topic.id}.json")).to include("numbat")
  end

  it "leaves a topic whose author opted out out of the summary email" do
    SiteSetting.editing_grace_period = 0
    Topic.update_all(created_at: 3.hours.ago)
    User.update_all(trust_level: 1)
    mail = ->(user) { UserNotifications.digest(user, since: 2.days.ago)&.html_part.to_s }
    expect(mail.call(outsider)).to include("Lighthouse")
    expect(mail.call(outsider)).not_to match(/quokka|numbat/)
    opt_out!
    expect(mail.call(outsider)).not_to include("Lighthouse")
    expect(mail.call(critic)).to include("Lighthouse")
    SiteSetting.npn_submissions_topic_preview_enabled = false
    expect(mail.call(outsider)).to include("Lighthouse")
  end
end
