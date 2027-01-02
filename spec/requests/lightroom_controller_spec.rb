# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::LightroomController do
  fab!(:group)
  fab!(:member) { Fabricate(:user, groups: [group]) }
  fab!(:other_member) { Fabricate(:user, groups: [group]) }

  let(:code) { SecureRandom.hex(32) }
  let(:base) { "/npn-submissions/lightroom/#{code}" }
  let(:path) { File.expand_path("../fixtures/images/srgb.jpg", __dir__) }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_lightroom_groups = group.id.to_s
  end

  def file(name = path)
    Rack::Test::UploadedFile.new(name, "image/jpeg")
  end

  def deliver(**params)
    post "#{base}/photograph.json", params: { file: file, **params }
  end

  def open?
    get "#{base}/open.json"
    response.parsed_body["open"]
  end

  it "hands a photograph from Lightroom to the form that waits for it" do
    expect(open?).to eq(false)

    sign_in(member)
    post "#{base}.json"
    expect(response.status).to eq(200)
    get "#{base}.json"
    expect(response.parsed_body).to eq("arrived" => false, "title" => nil, "keywords" => [])
    sign_out

    expect(open?).to eq(true)
    deliver(title: " Heron ", keywords: "Birds, Black and White,")
    expect(response.status).to eq(200)
    expect(open?).to eq(false)

    sign_in(member)
    get "#{base}.json"
    expect(response.parsed_body).to eq(
      "arrived" => true,
      "title" => "Heron",
      "keywords" => ["Birds", "Black and White"],
    )
    get "#{base}/photograph"
    expect(response.media_type).to eq("image/jpeg")
    expect(response.body.b).to eq(File.binread(path))

    delete "#{base}.json"
    expect(response.status).to eq(204)
    get "#{base}/photograph"
    expect(response.status).to eq(404)
  end

  it "takes the photograph without a CSRF token, also on a forum that requires a login" do
    SiteSetting.login_required = true
    DiscourseNpnSubmissions::LightroomHandoff.wait(member, code)
    ActionController::Base.allow_forgery_protection = true

    expect(open?).to eq(true)
    deliver
    expect(response.status).to eq(200)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  it "keeps no photograph that no form waits for, and only the first one" do
    deliver
    expect(response.status).to eq(422)
    expect(DiscourseNpnSubmissions::LightroomHandoff.photograph(code)).to be_nil

    DiscourseNpnSubmissions::LightroomHandoff.wait(member, code)
    deliver(title: "First")
    deliver(title: "Second")
    expect(response.status).to eq(422)
    state = DiscourseNpnSubmissions::LightroomHandoff.for_user(member, code)
    expect(state[:title]).to eq("First")
  end

  it "refuses what isn't a JPEG, or is too big" do
    DiscourseNpnSubmissions::LightroomHandoff.wait(member, code)

    deliver(file: file(File.expand_path("../fixtures/images/prophoto.png", __dir__)))
    expect(response.status).to eq(422)
    deliver(file: "words")
    expect(response.status).to eq(400)

    stub_const(DiscourseNpnSubmissions::LightroomHandoff, :MAX_BYTES, 10) { deliver }
    expect(response.status).to eq(422)
    expect(open?).to eq(true)
  end

  it "keeps a member's photograph from other members" do
    DiscourseNpnSubmissions::LightroomHandoff.wait(member, code)
    deliver
    sign_in(other_member)

    post "#{base}.json"
    expect(response.status).to eq(403)
    get "#{base}.json"
    expect(response.status).to eq(404)
    get "#{base}/photograph"
    expect(response.status).to eq(404)
    delete "#{base}.json"
    expect(response.status).to eq(404)
  end

  it "is closed to visitors, and to members outside its groups" do
    post "#{base}.json"
    expect(response.status).to eq(403)

    SiteSetting.npn_submissions_lightroom_groups = Group::AUTO_GROUPS[:admins].to_s
    sign_in(member)
    post "#{base}.json"
    expect(response.status).to eq(403)
  end
end
