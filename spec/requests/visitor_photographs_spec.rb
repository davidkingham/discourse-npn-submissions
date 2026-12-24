# frozen_string_literal: true

require "rails_helper"

describe "Photographs in a category that Category Lockdown locks" do
  before { skip("needs discourse-category-lockdown") if !defined?(::CategoryLockdown) }

  fab!(:members) { Fabricate(:group, name: "photograph_members") }
  fab!(:member) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:outsider) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:lapsed) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:admin)
  fab!(:category) { Fabricate(:category, name: "Critiques") }
  fab!(:open_category) { Fabricate(:category, name: "Articles") }
  fab!(:tag) { Fabricate(:tag, name: "seaside") }

  # As on a forum that keeps its photographs in S3 behind a CDN
  let(:files) { "//images.example.net" }
  let(:sizes) { [[400, 267], [800, 533], [1024, 683], [1200, 800], [2400, 1600]] }
  let(:photograph) { make_photograph(3600, 2400, sizes) }
  let(:other_photograph) { make_photograph(2600, 1700, [[690, 451], [1035, 677], [1380, 902]]) }
  let!(:topic) { make_topic("Lighthouse before the storm", category, photograph) }
  let!(:reply) do
    Fabricate(:post, topic: topic, user: member).tap do |post|
      post.update_columns(image_upload_id: other_photograph.id, cooked: lightbox(other_photograph))
    end
  end
  let!(:open_topic) do
    make_topic("An article for everyone", open_category, make_photograph(3000, 2000, sizes))
  end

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
    [member, lapsed].each { |user| members.add(user) }
    members.remove(lapsed)
    theme = Fabricate(:theme)
    theme.set_default!
    theme.theme_modifier_set.update!(topic_thumbnail_sizes: [[400, 400], [800, 800]])
    Theme.clear_cache!
    # As NPN's critique feed does
    DiscoursePluginRegistry.stubs(:topic_thumbnail_sizes).returns(
      [[400, 400], [800, 800], [1200, 1200], [2400, 2400]],
    )
  end

  def make_photograph(width, height, copies)
    Fabricate(:upload, width: width, height: height, filesize: 900.kilobytes).tap do |upload|
      upload.update_columns(url: "#{files}/original/3X/a/b/#{upload.sha1}.jpeg")
      copies.each { |size| add_copy(upload, *size) }
    end
  end

  def add_copy(upload, width, height)
    Fabricate(
      :optimized_image,
      upload: upload,
      width: width,
      height: height,
      url: "#{files}/optimized/3X/a/b/#{upload.sha1}_2_#{width}x#{height}.jpeg",
    )
  end

  def make_topic(title, category, upload)
    topic =
      Fabricate(
        :topic,
        title: title,
        category: category,
        user: member,
        tags: [tag],
        image_upload_id: upload&.id,
      )
    post = Fabricate(:post, topic: topic, user: member)
    return topic if !upload

    post.update_columns(image_upload_id: upload.id, cooked: lightbox(upload))
    upload.optimized_images.each do |copy|
      side = [copy.width, copy.height].max
      sides = side == 1024 ? [1024, 1024] : [side, side]
      TopicThumbnail.create!(
        upload_id: upload.id,
        optimized_image: copy,
        max_width: sides[0],
        max_height: sides[1],
      )
    end
    topic
  end

  # What Discourse writes into a post
  def lightbox(upload)
    copies = upload.optimized_images.order(:width).pluck(:url)
    <<~HTML
      <p>My photograph</p>
      <div class="lightbox-wrapper"><a class="lightbox" href="#{upload.url}" data-download-href="/uploads/short-url/#{upload.base62_sha1}.jpeg?dl=1" title="photo"><img src="#{copies.first}" alt="photo" data-base62-sha1="#{upload.base62_sha1}" width="690" height="460" srcset="#{copies.first}, #{copies[-2]} 1.5x, #{copies.last} 2x"></a></div>
      <p><a href="https://example.org/page">a link</a></p>
    HTML
  end

  # Each visitor asks in the way that a signed-in browser does.
  def answer_to(user, path, headers: browser)
    delete "/session/#{@signed_in}" if @signed_in
    @signed_in = user&.username
    sign_in(user) if user
    get path, headers: headers
    expect(response.status).to eq(200)
    response.body
  end

  def listed(user, path, topic)
    list = JSON.parse(answer_to(user, path)).then { |json| json["topic_list"] || json }
    list["topics"].find { |entry| entry["id"] == topic.id }
  end

  def widest_copy(text, upload)
    text.scan(/#{upload.sha1}_\d+_(\d+)x/).flatten.map(&:to_i).max
  end

  def names_original?(text, upload)
    text.match?(%r{/original/[^"\s]*#{upload.sha1}}) || text.include?(upload.base62_sha1)
  end

  it "still finds every class that it extends" do
    names = DiscourseNpnSubmissions::VisitorPhotographsExtension::TARGETS.keys
    expect(names.reject(&:safe_constantize)).to eq([])
  end

  it "gives guests, free accounts and lapsed members copies of at most 1200 pixels in the lists" do
    [
      "/latest.json",
      "#{category.url}.json",
      "#{tag.url}.json",
      "/top.json",
      "/filter.json?q=",
    ].each do |path|
      TopTopic.refresh! if path == "/top.json"
      [nil, outsider, lapsed].each do |person|
        entry = listed(person, path, topic)
        expect(names_original?(response.body, photograph)).to eq(false)
        expect(widest_copy(entry.to_json, photograph)).to eq(1200)
        # the shape of the photograph, for lists that leave room for it
        expect(entry["thumbnails"][0]).to include(
          "max_width" => nil,
          "width" => 3600,
          "height" => 2400,
          "url" => end_with("_2_1200x800.jpeg"),
        )
        expect(entry["thumbnails"].map { |size| size["width"] }).to eq([3600, 1200, 1024, 800, 400])
        expect(entry["image_url"]).to end_with("_2_1024x683.jpeg")
      end
    end
  end

  it "changes nothing for members and admins, or in open categories" do
    ask = -> do
      [
        [member, topic],
        [admin, topic],
        [nil, open_topic],
        [outsider, open_topic],
      ].map { |who, what| listed(who, "/latest.json", what) }
    end
    with_guard = ask.call
    expect(names_original?(with_guard[0].to_json, photograph)).to eq(true)
    expect(widest_copy(with_guard[0].to_json, photograph)).to eq(2400)
    SiteSetting.npn_submissions_guard_full_size_photographs = false
    expect(ask.call).to eq(with_guard)
  end

  it "goes back to what Discourse does with either setting off" do
    %i[
      npn_submissions_guard_full_size_photographs
      npn_submissions_guard_locked_posts
    ].each do |setting|
      SiteSetting.set(setting, false)
      expect(names_original?(listed(nil, "/latest.json", topic).to_json, photograph)).to eq(true)
      SiteSetting.set(setting, true)
    end
  end

  it "does the same for topics suggested under an open topic" do
    SiteSetting.suggested_topics = 5
    body = answer_to(nil, "#{open_topic.relative_url}.json")
    entry = JSON.parse(body)["suggested_topics"].find { |one| one["id"] == topic.id }
    expect(entry["image_url"]).to be_present
    expect(names_original?(body, photograph)).to eq(false)
    expect(widest_copy(body, photograph)).to eq(1200)
  end

  it "uses the largest copy when the one for sharing is missing" do
    small = make_photograph(1000, 700, [[400, 280], [800, 560]])
    small_topic = make_topic("A small photograph of a dune", category, small)
    expect(listed(nil, "/latest.json", small_topic)["image_url"]).to end_with("_2_800x560.jpeg")
    expect(answer_to(nil, "/latest.rss")).to include("#{small.sha1}_2_800x560.jpeg")
    expect(names_original?(response.body, small)).to eq(false)
    expect(listed(member, "/latest.json", small_topic)["image_url"]).to include("/original/")
  end

  it "shows a tiny picture as it is, and waits for the copies of any other" do
    tiny = make_topic("A tiny picture of a dune", category, make_photograph(180, 120, []))
    new = make_topic("A new photograph of a dune", category, make_photograph(3000, 2000, []))
    expect(listed(nil, "/latest.json", tiny)["image_url"]).to include("/original/")
    expect(listed(nil, "/latest.json", tiny)["thumbnails"].size).to eq(1)

    Discourse.redis.del(new.thumbnail_job_redis_key([]))
    expect_enqueued_with(job: :generate_topic_thumbnails) do
      entry = listed(nil, "/latest.json", new)
      expect(entry["image_url"]).to eq(nil)
      expect(entry["thumbnails"]).to eq(nil)
    end
    expect(listed(member, "/latest.json", new)["image_url"]).to include("/original/")
  end

  it "doesn't take a photograph of unknown size for a small one, or fetch it to find out" do
    unknown = make_photograph(3000, 2000, [])
    unknown.update_columns(width: nil, height: nil)
    unknown_topic = make_topic("A photograph of unknown size", category, unknown)
    Upload.any_instance.expects(:fix_dimensions!).never
    entry = listed(nil, "/latest.json", unknown_topic)
    expect(entry).to include("image_url" => nil, "thumbnails" => nil)
  end

  describe "the photographs that discourse-search-thumbnails adds to a search" do
    let(:new) { make_photograph(3000, 2000, []) }
    let(:addresses) do
      [photograph.url, other_photograph.optimized_images.last.url, new.url, files + "/a.jpeg"]
    end

    # As in that plugin, which a forum can do without
    def found(user, post)
      urls = addresses
      serializer =
        Class.new(SearchPostSerializer) do
          define_method(:image_search_data) { { urls: urls, total: 6 } }
          prepend DiscourseNpnSubmissions::VisitorPhotographsExtension::SearchPostSerializer
        end
      serializer.new(post, scope: Guardian.new(user), root: false).image_search_data
    end

    it "exchanges them for copies, and leaves out one that has none" do
      [nil, outsider, lapsed].each do |person|
        expect(found(person, reply)).to match(
          urls: [
            end_with("#{photograph.sha1}_2_1200x800.jpeg"),
            end_with("#{other_photograph.sha1}_2_1035x677.jpeg"),
            files + "/a.jpeg",
          ],
          total: 5,
        )
      end
    end

    it "leaves them alone for members, in open topics and with the setting off" do
      as_it_is = { urls: addresses, total: 6 }
      expect(found(member, reply)).to eq(as_it_is)
      expect(found(nil, open_topic.first_post)).to eq(as_it_is)
      SiteSetting.npn_submissions_guard_full_size_photographs = false
      expect(found(nil, reply)).to eq(as_it_is)
    end

    it "works on the answer to a real search" do
      if !SiteSetting.respond_to?(:search_thumbnails_enabled)
        skip("needs discourse-search-thumbnails")
      end
      SiteSetting.search_thumbnails_enabled = true
      SearchIndexer.enable
      post = topic.first_post
      post.update_columns(cooked: "<p>Lighthouse</p><p><img src=\"#{photograph.url}\"></p>")
      SearchIndexer.index(topic, force: true)
      SearchIndexer.index(post, force: true)
      [[nil, false], [outsider, false], [lapsed, false], [member, true]].each do |person, original|
        body = answer_to(person, "/search.json?q=lighthouse%20with:images")
        urls =
          JSON.parse(body)["posts"].find { |one| one["id"] == post.id }["image_search_data"]["urls"]
        expect(urls.size).to eq(1)
        expect(names_original?(body, photograph)).to eq(original)
        expect(widest_copy(body, photograph)).to eq(1200) if !original
      end
    end
  end

  it "keeps a topic without a photograph working" do
    bare = make_topic("A question without a photograph", category, nil)
    expect(listed(nil, "/latest.json", bare)).to include("image_url" => nil, "thumbnails" => nil)
  end

  it "keeps the original out of summary emails for people who can't open the topic" do
    TopicThumbnail.where(upload_id: photograph.id, max_width: 1024).destroy_all
    Topic.update_all(created_at: 2.days.ago)
    Post.update_all(created_at: 2.days.ago)
    mail = ->(user) { UserNotifications.digest(user, since: 1.month.ago).html_part.body.to_s }
    expect(names_original?(mail.call(outsider), photograph)).to eq(false)
    expect(mail.call(outsider)).to include("Lighthouse", "#{photograph.sha1}_2_1200x800")
    expect(names_original?(mail.call(member), photograph)).to eq(true)
  end

  describe "the page for search engines" do
    let(:page) { answer_to(nil, topic.relative_url, headers: search_engine) }

    it "shows the photographs in copies of at most 1200 pixels" do
      expect(page).to include("My photograph", "https://example.org/page")
      expect(names_original?(page, photograph)).to eq(false)
      expect(names_original?(page, other_photograph)).to eq(false)
      expect(widest_copy(page, photograph)).to eq(1200)
      expect(widest_copy(page, other_photograph)).to eq(1035)
      links = Nokogiri.HTML5(page).css("a.lightbox").map { |link| link["href"] }
      expect(links).to match([/_1200x800\.jpeg\z/, /_1035x677\.jpeg\z/])
      images = Nokogiri.HTML5(page).css("link[itemprop=image]").map { |link| link["href"] }
      expect(images).to all(match(%r{/optimized/}))
      expect(images).to be_present
    end

    it "exchanges an address that is written out, and leaves the page around it whole" do
      url = "https:#{photograph.url}"
      reply.update_columns(cooked: <<~HTML)
        <p>See <a href="#{url}">#{url}</a>.</p>
        <p id="next">Or <a href="/uploads/short-url/#{photograph.base62_sha1}.jpeg">this</a>.</p>
      HTML
      expect(names_original?(page, photograph)).to eq(false)
      following = Nokogiri.HTML5(page).at_css("p#next")
      expect(following.text).to eq("Or this.")
      expect(following.at_css("a")["href"]).to end_with("_2_1200x800.jpeg")
      expect(following.parent.at_css("p a").text).to end_with("_2_1200x800.jpeg")
    end

    it "takes out a large photograph that has no copy, and leaves other files" do
      large = make_photograph(3000, 2000, [])
      small = make_photograph(600, 400, [])
      document = Fabricate(:upload)
      document.update_columns(
        original_filename: "project.pdf",
        url: "#{files}/original/3X/a/b/#{document.sha1}.pdf",
        width: nil,
        height: nil,
      )
      reply.update_columns(image_upload_id: large.id, cooked: <<~HTML)
        <p><a href="https://example.org/portfolio"><img src="#{large.url}" alt="linked"></a></p>
        <p><img src="#{small.url}" alt="small"> <a href="#{document.url}">project</a></p>
      HTML
      expect(names_original?(page, large)).to eq(false)
      expect(page).to include("https://example.org/portfolio", small.url, document.url)
    end

    it "does the same in the version for programs" do
      markdown = answer_to(nil, "#{topic.relative_url}.md", headers: search_engine)
      expect(markdown).to include("My photograph")
      expect(names_original?(markdown, photograph)).to eq(false)
      expect(widest_copy(markdown, photograph).to_i).to be <= 1200
    end

    it "leaves the saved posts and open topics alone" do
      page
      expect(topic.first_post.reload.cooked).to include(photograph.url)
      ask = -> do
        Nokogiri
          .HTML5(answer_to(nil, open_topic.relative_url, headers: search_engine))
          .css(".topic-body, meta[property^=og]")
          .to_html
      end
      with_guard = ask.call
      expect(names_original?(with_guard, open_topic.image_upload)).to eq(true)
      SiteSetting.npn_submissions_guard_full_size_photographs = false
      expect(ask.call).to eq(with_guard)
    end

    it "is as it was with the setting off" do
      SiteSetting.npn_submissions_guard_full_size_photographs = false
      expect(names_original?(page, photograph)).to eq(true)
    end

    it "leaves the original in a member's topic page" do
      expect(names_original?(answer_to(member, "#{topic.relative_url}.json"), photograph)).to eq(
        true,
      )
    end
  end
end
