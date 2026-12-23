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

  # Where the forum takes someone who presses a Sign in button that names no page.
  def page_after_sign_in(return_path: "/")
    SiteSetting.discourse_connect_url = connect_url
    SiteSetting.discourse_connect_secret = "a made-up secret"
    SiteSetting.enable_discourse_connect = true

    get "/session/sso", params: { return_path: return_path }
    query = Rack::Utils.parse_query(URI.parse(response.location).query)
    nonce = Rack::Utils.parse_query(Base64.decode64(query["sso"]))["nonce"]

    sso = DiscourseConnectBase.new
    sso.sso_secret = SiteSetting.discourse_connect_secret
    sso.nonce = nonce
    sso.email = member.email
    sso.external_id = "1"
    get "/session/sso_login", params: Rack::Utils.parse_query(sso.payload)
    URI.parse(response.location).request_uri
  end

  it "names the topic a guest opened" do
    expect(address_for_page).to eq(url_with_topic)
    expect(address_for_app).to eq(url_with_topic)
  end

  it "names the topic for a signed-in reader without a membership" do
    sign_in(other_user)

    expect(address_for_page).to eq(url_with_topic)
    expect(address_for_app).to eq(url_with_topic)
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

      expect(address_for_page).to eq(plain_url)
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

    it "goes to the forum's first page when the topic wasn't named" do
      topic.update!(visible: false)
      address_for_page

      expect(page_after_sign_in).to eq("/")
    end
  end
end
