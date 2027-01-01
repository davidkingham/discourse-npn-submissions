# frozen_string_literal: true

RSpec.describe "Photographs in summary emails" do
  fab!(:author) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:reader, :user)
  fab!(:photograph) { Fabricate(:image_upload, width: 2000, height: 1000) }
  fab!(:topic) do
    Fabricate(
      :topic,
      user: author,
      title: "A quiet morning at the lake",
      image_upload: photograph,
      created_at: 2.days.ago,
    )
  end
  fab!(:post) { Fabricate(:post, topic: topic, user: author, created_at: 2.days.ago) }

  before { SiteSetting.npn_submissions_enabled = true }

  def mail
    message = UserNotifications.digest(reader, since: 1.week.ago)
    Nokogiri.HTML5(Email::Renderer.new(message).html)
  end

  def photographs(page)
    page.css(".digest-topic-photograph img")
  end

  it "shows the photograph at the width of the column, with a link to the topic" do
    image = photographs(mail).first
    expect(image["style"]).to include("width:618px", "max-width:100%", "height:auto")
    expect(image["src"]).to end_with(photograph.url)
    expect(image.parent["href"]).to eq(topic.url)
    expect(image["alt"]).to eq(topic.title)
  end

  it "keeps a tall photograph within the height" do
    photograph.update!(width: 1000, height: 2000)
    expect(photographs(mail).first["style"]).to include("width:300px")
  end

  it "doesn't enlarge a small photograph" do
    photograph.update!(width: 400, height: 300)
    expect(photographs(mail).first["style"]).to include("width:400px")
  end

  it "shows a topic without a photograph" do
    topic.update!(image_upload: nil)
    page = mail
    expect(photographs(page)).to be_empty
    expect(page.text).to include(topic.title)
  end

  it "leaves Discourse's thumbnail when the setting or the plugin is off" do
    SiteSetting.npn_submissions_large_digest_photographs = false
    page = mail
    expect(photographs(page)).to be_empty
    expect(page.to_html).to include("max-height:64px")

    SiteSetting.npn_submissions_large_digest_photographs = true
    SiteSetting.npn_submissions_enabled = false
    expect(photographs(mail)).to be_empty
  end
end
