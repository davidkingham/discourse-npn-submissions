# frozen_string_literal: true

require "rails_helper"

describe "The submission data on a topic page" do
  fab!(:photographer) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:member) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:moderator)
  fab!(:first_post) { Fabricate(:post, user: photographer) }
  fab!(:topic) { first_post.topic }
  fab!(:reply) { Fabricate(:post, topic: topic, user: member) }
  fab!(:upload) { Fabricate(:upload, user: photographer) }
  fab!(:second_upload) { Fabricate(:upload, user: photographer) }

  let(:answers) do
    %w[
      about_this_image
      technical_details
      creative_intent
      creative_direction
      questions_for_viewers
      feedback_after
      feedback_requested
    ]
  end
  let(:fields) { answers.map { |answer| "npn_#{answer}" } + ["npn_project_images"] }

  before do
    SiteSetting.npn_submissions_enabled = true

    DiscourseNpnSubmissions::Submission.create!(
      user_id: photographer.id,
      topic_id: topic.id,
      submission_type: "project",
      status: "submitted",
      data: {
        "method" => "images",
        "images" => [{ "upload_id" => upload.id, "note" => "Opening frame" }],
        "fields" => answers.index_with("An answer"),
      },
    )
    topic.upsert_custom_fields(
      DiscourseNpnSubmissions::TopicMetadata::SUBMISSION_TYPE_KEY => "project_critique",
    )
  end

  def page_for_guest(path = "/t/#{topic.id}.json")
    get path
    expect(response.status).to eq(200)
    response.parsed_body
  end

  def page_for(reader, path = "/t/#{topic.id}.json")
    sign_in(reader)
    page_for_guest(path)
  end

  def fields_for_guest(...) = page_for_guest(...).compact.keys & fields
  def fields_for(...) = page_for(...).compact.keys & fields

  def expect_for_every_reader
    expect(fields_for_guest).to match_array(fields)
    expect(fields_for(member)).to match_array(fields)
    expect(fields_for(photographer)).to match_array(fields)
    expect(fields_for(moderator)).to match_array(fields)
  end

  it "goes to every reader" do
    expect_for_every_reader
  end

  it "respects the visibility of a hidden post" do
    first_post.hide!(PostActionType.types[:inappropriate])

    expect(fields_for_guest).to be_empty
    expect(fields_for(member)).to be_empty
    expect(fields_for(photographer)).to match_array(fields)
    expect(fields_for(moderator)).to match_array(fields)

    first_post.unhide!
    sign_out
    expect_for_every_reader
  end

  it "respects it on a page without the first post" do
    first_post.hide!(PostActionType.types[:inappropriate])
    later_page = "/t/#{topic.id}.json?page=2"

    TopicView.stubs(:chunk_size).returns(1)
    expect(page_for(member, later_page).dig("post_stream", "posts").sole["id"]).to eq(reply.id)
    expect(fields_for(member, later_page)).to be_empty
    expect(fields_for(photographer, later_page)).to match_array(fields)
    expect(fields_for(moderator, later_page)).to match_array(fields)
  end

  it "respects Discourse's setting for who can see hidden posts" do
    group = Fabricate(:group)
    group.add(member)
    SiteSetting.hidden_post_visible_groups = "#{SiteSetting.hidden_post_visible_groups}|#{group.id}"
    first_post.hide!(PostActionType.types[:inappropriate])

    expect(fields_for_guest).to be_empty
    expect(fields_for(member)).to match_array(fields)
  end

  it "respects that the photographer deleted the post" do
    PostDestroyer.new(photographer, first_post).destroy
    expect(first_post.reload.user_deleted).to eq(true)

    expect(fields_for_guest).to be_empty
    expect(fields_for(member)).to be_empty
    expect(fields_for(photographer)).to be_empty
    expect(fields_for(moderator)).to be_empty

    PostDestroyer.new(photographer, first_post).recover
    sign_out
    expect_for_every_reader
  end

  it "stays with a deleted topic for those who can still open it" do
    PostDestroyer.new(moderator, first_post).destroy

    expect(fields_for(moderator)).to match_array(fields)
    TopicView.stubs(:chunk_size).returns(1)
    expect(fields_for(moderator, "/t/#{topic.id}.json?page=2")).to match_array(fields)
  end

  it "leaves Edit with form to Discourse's own rules for editing" do
    first_post.hide!(PostActionType.types[:inappropriate])
    expect(page_for(member)).not_to have_key("npn_edit_submission_id")
    expect(page_for(photographer)).not_to have_key("npn_edit_submission_id")
    expect(page_for(moderator)).to have_key("npn_edit_submission_id")

    cooldown = SiteSetting.cooldown_minutes_after_hiding_posts
    first_post.update!(hidden_at: (cooldown + 1).minutes.ago)
    expect(page_for(photographer)).to have_key("npn_edit_submission_id")

    PostDestroyer.new(photographer, first_post).destroy
    expect(page_for(photographer)).not_to have_key("npn_edit_submission_id")
    expect(page_for(moderator)).to have_key("npn_edit_submission_id")
  end

  it "respects the visibility of a project's images that are read from the post" do
    DiscourseNpnSubmissions::Submission.where(topic_id: topic.id).delete_all
    topic.tags << Fabricate(:tag, name: SiteSetting.npn_submissions_project_fallback_tag)
    first_post.update!(raw: <<~MD)
      ### Image Sequence

      ![one](#{upload.short_url})

      ![two](#{second_upload.short_url})
    MD
    expect(fields_for(member)).to eq(["npn_project_images"])

    first_post.hide!(PostActionType.types[:inappropriate])
    expect(fields_for(member)).to be_empty
    expect(fields_for(photographer)).to eq(["npn_project_images"])
    expect(fields_for(moderator)).to eq(["npn_project_images"])
  end
end
