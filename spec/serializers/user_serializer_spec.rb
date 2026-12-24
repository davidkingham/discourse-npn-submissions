# frozen_string_literal: true

require "rails_helper"

# Setup leads a member on to the introduction form when this flag is true.
describe UserSerializer do
  fab!(:members, :group)
  fab!(:member, :user)
  fab!(:introductions, :category)

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = members.id.to_s
    SiteSetting.npn_submissions_introduction_category_id = introductions.id.to_s
    members.add(member)
  end

  def flag(user = member, viewer: user)
    UserSerializer.new(user, scope: Guardian.new(viewer), root: false).as_json[
      :npn_invite_introduction
    ]
  end

  it "invites a member who has no introduction, whatever else they posted" do
    Fabricate(:topic, user: member)
    Fabricate(:topic, category: introductions)
    expect(flag).to eq(true)
  end

  it "doesn't invite a member who has introduced themselves" do
    Fabricate(:topic, user: member, category: introductions)
    expect(flag).to eq(false)
  end

  it "invites again when the introduction was deleted" do
    Fabricate(:topic, user: member, category: introductions).trash!
    expect(flag).to eq(true)
  end

  it "doesn't invite someone who can't post" do
    expect(flag(Fabricate(:user))).to eq(false)
  end

  it "doesn't invite when no introductions category is set" do
    SiteSetting.npn_submissions_introduction_category_id = ""
    expect(flag).to eq(false)
  end

  it "says nothing on someone else's profile, or with the plugin off" do
    expect(flag(member, viewer: Fabricate(:admin))).to be_nil
    SiteSetting.npn_submissions_enabled = false
    expect(flag).to be_nil
  end
end
