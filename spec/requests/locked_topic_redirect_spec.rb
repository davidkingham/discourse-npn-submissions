# frozen_string_literal: true

require "rails_helper"

describe "Where Category Lockdown sends the readers it turns away" do
  fab!(:members, :group)
  fab!(:members_only) do
    Fabricate(:category).tap do |category|
      category.custom_fields["lockdown_enabled"] = "true"
      category.custom_fields["lockdown_allowed_groups"] = members.name
      category.custom_fields["redirect_url"] = "https://www.example.com/member-hub/?from=forum"
      category.save!
    end
  end
  fab!(:topic) { Fabricate(:topic, category: members_only) }
  fab!(:photograph) { Fabricate(:post, topic: topic) }
  fab!(:member) { Fabricate(:user, groups: [members]) }
  fab!(:other_user, :user)

  let(:plain_url) { "https://www.example.com/member-hub/?from=forum" }
  let(:url_with_topic) { "#{plain_url}&topic=#{topic.id}" }
  let(:url_when_signed_in) { "#{url_with_topic}&signed-in=forum" }
  let(:connect_url) { "https://signin.example.com/connect" }

  before do
    skip "Needs discourse-category-lockdown" if !defined?(::CategoryLockdown)
    SiteSetting.category_lockdown_enabled = true
    SiteSetting.npn_submissions_enabled = true
  end

  def address_for_page
    get topic.relative_url
    expect(response.status).to eq(302)
    response.location
  end

  def address_for_app
    get "#{topic.relative_url}.json"
    expect(response.status).to eq(402)
    expect(response.parsed_body.keys).to contain_exactly("error", "redirect_url")
    response.parsed_body["redirect_url"]
  end

  def press_sign_in(return_path: "/", from: plain_url, hub: nil)
    get "/session/sso", params: { return_path:, hub: }.compact, headers: { "Referer" => from }
    expect(response.location).to start_with(connect_url)
  end

  # Where someone ends up after pressing Sign in on the page `from`.
  def page_after_sign_in(return_path: "/", from: plain_url, hub: nil, as: member)
    press_sign_in(return_path:, from:, hub:)
    query = Rack::Utils.parse_query(URI.parse(response.location).query)
    nonce = Rack::Utils.parse_query(Base64.decode64(query["sso"]))["nonce"]

    sso = DiscourseConnectBase.new
    sso.sso_secret = SiteSetting.discourse_connect_secret
    sso.nonce = nonce
    sso.email = as.email
    sso.external_id = as.id.to_s
    get "/session/sso_login", params: Rack::Utils.parse_query(sso.payload)
    URI.parse(response.location).request_uri
  end

  it "names the topic a guest opened" do
    expect(address_for_page).to eq(url_with_topic)
    expect(address_for_app).to eq(url_with_topic)
  end

  it "names the topic for a signed-in reader without a membership, and says they're signed in" do
    sign_in(other_user)

    expect(address_for_page).to eq(url_when_signed_in)
    expect(address_for_app).to eq(url_when_signed_in)
  end

  it "leaves members alone" do
    sign_in(member)
    get topic.relative_url

    expect(response.status).to eq(200)
  end

  it "keeps the rest of the address" do
    members_only.custom_fields["redirect_url"] = "/welcome?a=b%20c&d&from=forum#trial"
    members_only.save!

    expect(address_for_page).to end_with("/welcome?a=b%20c&d&from=forum&topic=#{topic.id}#trial")
  end

  it "keeps the address of a page that didn't ask for the topic" do
    sign_in(other_user)

    [
      "https://www.example.com/join",
      "https://www.example.com/?from=forums",
      "https://www.example.com/a b?from=forum",
    ].each do |url|
      members_only.custom_fields["redirect_url"] = url
      members_only.save!

      expect(address_for_app).to eq(url)
    end
  end

  it "does nothing while the plugin is off" do
    SiteSetting.npn_submissions_enabled = false

    expect(address_for_page).to eq(plain_url)
  end

  it "falls back to Category Lockdown's own answer after an error" do
    TopicQuery.any_instance.stubs(:latest_results).raises(ActiveRecord::StatementTimeout)

    expect(address_for_page).to eq(plain_url)
    expect(address_for_app).to eq(plain_url)
  end

  it "changes nothing for search engines" do
    crawler = { "HTTP_USER_AGENT" => "Googlebot" }

    SiteSetting.category_lockdown_allow_crawlers = true
    get topic.relative_url, headers: crawler
    expect(response.status).to eq(200)

    SiteSetting.category_lockdown_allow_crawlers = false
    get topic.relative_url, headers: crawler
    expect(response).to redirect_to(plain_url)
  end

  describe "a topic that isn't in the lists guests see" do
    it "isn't named for a signed-in reader either, but the address says they're signed in" do
      topic.update!(visible: false)
      sign_in(other_user)

      expect(address_for_app).to eq("#{plain_url}&signed-in=forum")
      expect(address_for_page).to eq("#{plain_url}&signed-in=forum")
    end

    it "isn't named when it's unlisted" do
      topic.update!(visible: false)

      expect(address_for_app).to eq(plain_url)
      expect(address_for_page).to eq(plain_url)
    end

    it "isn't named when its photograph is blurred" do
      photograph.update_columns(cooked: <<~HTML)
        <div class="spoiler"><p><img src="/images/a.png"></p></div>
      HTML

      expect(address_for_page).to eq(plain_url)
    end

    it "isn't named when it's the category's own description" do
      topic.update!(title: "About this made-up category")
      members_only.update!(topic_id: topic.id)

      expect(address_for_page).to eq(plain_url)
    end

    it "isn't named for a reader who can see a category that guests can't" do
      readers = Fabricate(:group, users: [other_user])
      members_only.set_permissions(readers => :readonly)
      members_only.save!
      sign_in(other_user)

      expect(address_for_page).to eq("#{plain_url}&signed-in=forum")
    end

    it "isn't found when it's deleted, private or a message" do
      deleted = Fabricate(:topic, category: members_only, deleted_at: 1.day.ago)
      private_topic = Fabricate(:topic, category: Fabricate(:private_category, group: members))
      message = Fabricate(:private_message_topic)
      private_topic.category.custom_fields.merge!(members_only.custom_fields)
      private_topic.category.save!

      [deleted, private_topic, message].each do |hidden|
        get "#{hidden.relative_url}.json"

        expect(response.status).to be_in([403, 404])
        expect(response.body).not_to include("example.com")
      end
    end
  end

  describe "signing in afterwards" do
    before do
      SiteSetting.discourse_connect_url = connect_url
      SiteSetting.discourse_connect_secret = "a made-up secret"
      SiteSetting.enable_discourse_connect = true
    end

    it "comes back to the topic" do
      address_for_page

      expect(page_after_sign_in).to eq(topic.relative_url)
    end

    it "comes back to the topic pressed inside the forum" do
      address_for_app

      expect(page_after_sign_in).to eq(topic.relative_url)
    end

    it "goes to another page when the Sign in button names one" do
      address_for_page

      expect(page_after_sign_in(return_path: "/latest")).to eq("/latest")
    end

    it "comes back to the topic when the browser doesn't say where the press was" do
      [nil, "not an address", "mailto:"].each do |from|
        address_for_page

        expect(page_after_sign_in(from: from)).to eq(topic.relative_url)
        delete "/session/#{member.username}", xhr: true
      end
    end

    it "comes back only once" do
      address_for_page
      page_after_sign_in
      delete "/session/#{member.username}", xhr: true

      expect(page_after_sign_in).to eq("/")
    end

    it "goes to the forum's first page when the account can't read the topic" do
      address_for_page
      expect(page_after_sign_in(as: other_user)).to eq(topic.relative_url)

      get topic.relative_url
      expect(response).to redirect_to("/")

      expect(address_for_page).to eq(url_when_signed_in)
    end

    it "goes back to a page that has words for an account that can't read the topic" do
      address_for_page
      expect(page_after_sign_in(hub: "1", as: other_user)).to eq(topic.relative_url)

      expect(address_for_page).to eq(url_when_signed_in)
    end

    it "opens the topic for a signed-in reader whose membership the forum didn't know about" do
      sign_in(other_user)
      address_for_page
      members.add(other_user)

      expect(page_after_sign_in(hub: "1", as: other_user)).to eq(topic.relative_url)
      get topic.relative_url
      expect(response.status).to eq(200)
    end

    it "goes by its number to a topic that isn't in the lists guests see" do
      topic.update!(visible: false)
      sign_in(other_user)
      address_for_page
      expect(page_after_sign_in(hub: "1", as: other_user)).to eq("/t/#{topic.id}")

      members.add(other_user)
      get "/t/#{topic.id}"
      expect(response).to redirect_to(topic.relative_url)
    end

    it "forgets a sign-in that was given up" do
      address_for_page
      press_sign_in
      page_after_sign_in(from: "#{Discourse.base_url}/latest", as: other_user)

      expect(address_for_page).to eq(url_when_signed_in)
    end

    it "leaves the forum's own Log in button alone" do
      address_for_page

      expect(page_after_sign_in(from: "#{Discourse.base_url}/latest")).to eq("/")
      delete "/session/#{member.username}", xhr: true
      expect(page_after_sign_in).to eq("/")
    end

    it "comes back to the topic page the forum's own Log in button was pressed on" do
      open_topic = Fabricate(:post).topic
      address_for_page

      page = "#{Discourse.base_url}#{open_topic.relative_url}/1?page=1"
      expect(page_after_sign_in(from: page)).to eq("#{open_topic.relative_url}/1")
      delete "/session/#{member.username}", xhr: true

      # Not the topic they were turned away from, which was forgotten above
      expect(page_after_sign_in).to eq("/")
    end

    it "goes where Discourse remembers the reader was going, but not from a topic page" do
      open_topic = Fabricate(:post).topic

      cookies[:destination_url] = "/categories"
      expect(page_after_sign_in(from: "#{Discourse.base_url}/login")).to eq("/categories")
      delete "/session/#{member.username}", xhr: true

      cookies[:destination_url] = "/categories"
      page = "#{Discourse.base_url}#{open_topic.relative_url}"
      expect(page_after_sign_in(from: page)).to eq(open_topic.relative_url)
    end

    it "takes no topic address from another site" do
      expect(page_after_sign_in(from: "https://www.example.org/t/slug/1")).to eq("/")
    end

    it "leaves a sign-in that Discourse starts itself alone" do
      address_for_page

      expect(page_after_sign_in(return_path: nil)).to eq("/")
    end

    it "goes to the forum's first page when the topic wasn't named" do
      topic.update!(visible: false)
      address_for_page

      expect(page_after_sign_in).to eq("/")
    end
  end
end
