# frozen_string_literal: true

require "rails_helper"

# /submit reads these two flags to choose between the form, a pointer to the
# Member Hub (signed in, just not a member), and the plain "no permission" line.
describe CurrentUserSerializer do
  fab!(:members, :group)
  fab!(:member, :user)
  fab!(:free_account, :user)
  fab!(:admin)

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = members.id.to_s
    members.add(member)
  end

  def serialized(user)
    CurrentUserSerializer.new(user, scope: Guardian.new(user), root: false).as_json
  end

  it "lets a member post, with no Member Hub pointer" do
    json = serialized(member)
    expect(json[:can_npn_submit]).to eq(true)
    expect(json[:npn_submit_needs_membership]).to eq(false)
  end

  it "points an account outside the allowed groups to the Member Hub" do
    json = serialized(free_account)
    expect(json[:can_npn_submit]).to eq(false)
    expect(json[:npn_submit_needs_membership]).to eq(true)
  end

  it "doesn't point a silenced account to the Member Hub" do
    free_account.update!(silenced_till: 1.day.from_now)
    json = serialized(free_account)
    expect(json[:can_npn_submit]).to eq(false)
    expect(json[:npn_submit_needs_membership]).to eq(false)
  end

  it "doesn't point a silenced member to the Member Hub either" do
    member.update!(silenced_till: 1.day.from_now)
    json = serialized(member)
    expect(json[:can_npn_submit]).to eq(false)
    expect(json[:npn_submit_needs_membership]).to eq(false)
  end

  it "lets an admin post without being in a group" do
    json = serialized(admin)
    expect(json[:can_npn_submit]).to eq(true)
    expect(json[:npn_submit_needs_membership]).to eq(false)
  end
end
