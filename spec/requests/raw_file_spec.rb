# frozen_string_literal: true

require "rails_helper"

describe "The raw file behind a finished photograph" do
  fab!(:group)
  fab!(:user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:other_user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)
  fab!(:tag) { Fabricate(:tag, name: "landscape") }
  fab!(:finished) { Fabricate(:image_upload, user: user, color: "red", created_at: 5.days.ago) }
  fab!(:raw) { Fabricate(:image_upload, user: user, color: "blue", created_at: 5.days.ago) }
  fab!(:new_raw) { Fabricate(:image_upload, user: user, color: "green", created_at: 5.days.ago) }
  fab!(:foreign_upload) { Fabricate(:upload, user: other_user) }

  before do
    SiteSetting.tagging_enabled = true
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    group.add(user)
    group.add(other_user)
    sign_in(user)
  end

  def form(style: "standard", **extra)
    {
      submission_type: "image",
      critique_style: style,
      title: "Reeds in the fog",
      data: {
        feedback_focus: "artistic",
        images: [{ upload_id: finished.id, note: "" }],
        tags: %w[landscape],
        fields: {
          feedback_requested: "Does it work?",
          questions_for_viewers: "What do you notice?",
        },
        **extra,
      },
    }
  end

  def raw_data
    {
      raw_file_upload_id: raw.id,
      raw_file_note: "I darkened the sky.",
      raw_file_compare: "side_by_side",
    }
  end

  def submit!(**options)
    post "/npn-submissions/submissions.json", params: form(**options), as: :json
    expect(response.status).to eq(200)
    DiscourseNpnSubmissions::Submission.find(response.parsed_body["submission"]["id"])
  end

  # The helper in core doesn't name the member, and then nobody is signed out.
  def sign_out(member)
    delete "/session/#{member.username}"
    get "/session/current.json"
    expect(response.status).to eq(404)
  end

  def put_raw(submission, params)
    put "/npn-submissions/submissions/#{submission.id}/raw-file.json", params: params, as: :json
  end

  def delete_raw(submission)
    delete "/npn-submissions/submissions/#{submission.id}/raw-file.json"
  end

  def topic_json(submission)
    get "/t/#{submission.topic_id}.json"
    response.parsed_body
  end

  def raw_rows(submission)
    submission.submission_uploads.where(role: "raw_file").pluck(:upload_id)
  end

  describe "sent with the form" do
    it "is shown beside the post and not in it" do
      submission = submit!(**raw_data)
      first_post = submission.topic.first_post

      expect(first_post.raw).to include(finished.short_url)
      expect(first_post.raw).not_to include(raw.short_url)
      expect(first_post.raw).not_to include("darkened the sky")
      expect(raw_rows(submission)).to eq([raw.id])
      expect(submission.topic.custom_fields["npn_original_image_upload_ids"].to_s).not_to include(
        raw.id.to_s,
      )

      json = topic_json(submission)["npn_raw_file"]
      expect(json["raw"]).to include("id" => raw.id, "width" => raw.width, "height" => raw.height)
      expect(json["finished"]).to include(
        "id" => finished.id,
        "base62_sha1" => finished.base62_sha1,
      )
      expect(json).to include(
        "note" => "I darkened the sky.",
        "compare" => "side_by_side",
        "first_impressions" => false,
      )
    end

    it "is marked as hidden in a post that asks for first impressions" do
      submission = submit!(style: "reaction", **raw_data)
      expect(topic_json(submission)["npn_raw_file"]["first_impressions"]).to eq(true)
    end

    it "can't be the finished photograph, or somebody else's file" do
      post "/npn-submissions/submissions.json",
           params: form(raw_file_upload_id: finished.id),
           as: :json
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"].first).to include("same file")

      post "/npn-submissions/submissions.json",
           params: form(raw_file_upload_id: foreign_upload.id),
           as: :json
      expect(response.status).to eq(422)
    end

    it "comes back with a draft" do
      post "/npn-submissions/drafts.json", params: form(**raw_data), as: :json
      get "/npn-submissions/drafts.json"
      draft = response.parsed_body["drafts"].first
      expect(draft["raw_file"]).to include("id" => raw.id, "width" => raw.width)
      expect(draft["data"]["raw_file_note"]).to eq("I darkened the sky.")

      post "/npn-submissions/drafts.json",
           params: form(raw_file_upload_id: foreign_upload.id),
           as: :json
      expect(response.parsed_body["submission"]["raw_file"]).to eq(nil)
      expect(response.body).not_to include(foreign_upload.url)
    end

    it "changes when the post is edited with the form, and stays when the form doesn't know it" do
      submission = submit!(**raw_data)
      path = "/npn-submissions/submissions/#{submission.id}.json"

      put path, params: form, as: :json
      expect(response.status).to eq(200)
      expect(raw_rows(submission)).to eq([raw.id])

      put path, params: form(raw_file_upload_id: new_raw.id), as: :json
      expect(raw_rows(submission)).to eq([new_raw.id])

      put path, params: form(raw_file_upload_id: nil), as: :json
      expect(response.status).to eq(200)
      expect(raw_rows(submission)).to be_empty
    end
  end

  describe "added later" do
    let!(:submission) { submit! }

    it "can be added, changed and removed after replies, without touching the post" do
      Fabricate(:post, topic: submission.topic, user: other_user)
      first_post = submission.topic.first_post
      before = [first_post.raw, first_post.version]

      json = topic_json(submission)
      expect(json).not_to have_key("npn_raw_file")
      expect(json["npn_raw_file_editor"]).to include("submission_id" => submission.id)
      expect(json["npn_raw_file_editor"]["finished"]["id"]).to eq(finished.id)

      put_raw(submission, upload_id: raw.id, note: "Warmer light", compare: "slider")
      expect(response.status).to eq(200)
      saved = response.parsed_body["raw_file"]
      expect(saved["raw"]["id"]).to eq(raw.id)
      expect(topic_json(submission)["npn_raw_file"]).to eq(saved)

      put_raw(submission, upload_id: new_raw.id, note: "", compare: "diagonal")
      expect(response.parsed_body["raw_file"]).to include("note" => nil, "compare" => nil)
      expect(raw_rows(submission)).to eq([new_raw.id])

      delete_raw(submission)
      expect(response.status).to eq(204)
      expect(raw_rows(submission)).to be_empty
      expect(topic_json(submission)).not_to have_key("npn_raw_file")

      first_post.reload
      expect([first_post.raw, first_post.version]).to eq(before)
      expect(
        DiscourseNpnSubmissions::Editor.edited_outside_form?(submission.reload, first_post),
      ).to eq(false)
    end

    it "refuses the finished photograph and files that aren't the author's" do
      [finished.id, foreign_upload.id, Upload.maximum(:id) + 50].each do |id|
        put_raw(submission, upload_id: id)
        expect(response.status).to eq(422)
      end
      expect(raw_rows(submission)).to be_empty
    end

    it "cuts a note that is too long" do
      put_raw(submission, upload_id: raw.id, note: "a" * 1500)
      expect(response.parsed_body["raw_file"]["note"].length).to eq(1000)
    end

    it "is for the author alone" do
      sign_in(other_user)
      expect(topic_json(submission)).not_to have_key("npn_raw_file_editor")
      put_raw(submission, upload_id: foreign_upload.id)
      expect(response.status).to eq(403)
      delete_raw(submission)
      expect(response.status).to eq(403)

      sign_out(other_user)
      put_raw(submission, upload_id: raw.id)
      expect(response.status).to eq(403)
    end

    it "isn't offered for other types, or in a challenge for a set of images" do
      submission.update!(submission_type: "new_member_image")
      expect(topic_json(submission)).not_to have_key("npn_raw_file_editor")
      put_raw(submission, upload_id: raw.id)
      expect(response.status).to eq(404)

      submission.update!(submission_type: "weekly_challenge")
      expect(topic_json(submission)).to have_key("npn_raw_file_editor")

      SiteSetting.npn_submissions_image_set_challenge_ids = "12"
      submission.topic.upsert_custom_fields(
        DiscourseNpnSubmissions::TopicMetadata::WP_CHALLENGE_ID_KEY => 12,
      )
      expect(topic_json(submission)).not_to have_key("npn_raw_file_editor")
    end
  end

  describe "who sees it" do
    let!(:submission) { submit!(**raw_data) }

    it "is for members who can see the post" do
      sign_in(other_user)
      expect(topic_json(submission)).to have_key("npn_raw_file")

      submission.topic.first_post.update!(hidden: true)
      expect(topic_json(submission)).not_to have_key("npn_raw_file")
    end

    it "isn't sent to guests" do
      sign_out(user)
      expect(topic_json(submission)).not_to have_key("npn_raw_file")
      expect(response.body).not_to include(raw.url)
    end
  end

  it "is kept when Discourse deletes files that nothing uses" do
    SiteSetting.clean_up_uploads = true
    submission = submit!(**raw_data)
    raw_id, unused_id = raw.id, new_raw.id
    clean_up = -> { Jobs::CleanUpUploads.new.tap(&:reset_last_cleanup!).execute(nil) }

    clean_up.call
    expect(Upload.exists?(raw_id)).to eq(true)
    expect(Upload.exists?(unused_id)).to eq(false)

    delete_raw(submission)
    clean_up.call
    expect(Upload.exists?(raw_id)).to eq(false)
  end
end
