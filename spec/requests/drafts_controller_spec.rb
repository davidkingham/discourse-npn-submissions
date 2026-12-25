# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::DraftsController do
  fab!(:group)
  fab!(:user)
  fab!(:other_user, :user)

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    group.add(user)
  end

  describe "GET #index" do
    it "returns the user's own drafts under a `drafts` root, with hydrated images" do
      upload = Fabricate(:upload, user: user)
      DiscourseNpnSubmissions::DraftStore.create(
        user,
        submission_type: "image",
        title: "My draft",
        data: {
          "images" => [{ "upload_id" => upload.id, "note" => "wide crop" }],
        },
      )

      sign_in(user)
      get "/npn-submissions/drafts.json"

      expect(response.status).to eq(200)
      drafts = response.parsed_body["drafts"]
      expect(drafts.size).to eq(1)

      draft = drafts.first
      expect(draft["title"]).to eq("My draft")

      image = draft["images"].first
      expect(image["id"]).to eq(upload.id)
      expect(image["url"]).to be_present
      expect(image["note"]).to eq("wide crop")
    end

    it "preserves the submission_type so weekly challenge drafts are distinguishable" do
      DiscourseNpnSubmissions::DraftStore.create(
        user,
        submission_type: "weekly_challenge",
        title: "WC draft",
      )

      sign_in(user)
      get "/npn-submissions/drafts.json"

      draft = response.parsed_body["drafts"].find { |d| d["title"] == "WC draft" }
      expect(draft["submission_type"]).to eq("weekly_challenge")
    end

    it "preserves project submission_type and method for project drafts" do
      DiscourseNpnSubmissions::DraftStore.create(
        user,
        submission_type: "project",
        title: "Project draft",
        data: {
          "method" => "pdf",
        },
      )

      sign_in(user)
      get "/npn-submissions/drafts.json"

      draft = response.parsed_body["drafts"].find { |d| d["title"] == "Project draft" }
      expect(draft["submission_type"]).to eq("project")
      expect(draft["data"]["method"]).to eq("pdf")
    end

    it "round-trips the processing-examples preference so the form restores it" do
      DiscourseNpnSubmissions::DraftStore.create(
        user,
        submission_type: "image",
        title: "Opted-out draft",
        data: {
          "processing_examples_allowed" => false,
        },
      )

      sign_in(user)
      get "/npn-submissions/drafts.json"

      draft = response.parsed_body["drafts"].find { |d| d["title"] == "Opted-out draft" }
      expect(draft["data"]["processing_examples_allowed"]).to eq(false)
    end

    it "does not return another user's drafts" do
      DiscourseNpnSubmissions::DraftStore.create(
        other_user,
        submission_type: "image",
        title: "Theirs",
      )

      sign_in(user)
      get "/npn-submissions/drafts.json"

      expect(response.status).to eq(200)
      expect(response.parsed_body["drafts"]).to eq([])
    end

    it "forbids users who are not allowed to submit" do
      sign_in(other_user) # signed in, but not in the allowed group

      get "/npn-submissions/drafts.json"
      expect(response.status).to eq(403)
    end

    it "requires authentication" do
      get "/npn-submissions/drafts.json"
      expect(response.status).to eq(403)
    end

    describe "files that are gone" do
      fab!(:upload) { Fabricate(:upload, user: user) }

      def create(type, data)
        DiscourseNpnSubmissions::DraftStore.create(user, submission_type: type, data: data)
      end

      # The newest draft first.
      def all_missing_files
        sign_in(user)
        get "/npn-submissions/drafts.json"
        expect(response.status).to eq(200)
        response.parsed_body["drafts"].map { |draft| draft["missing_files"] }
      end

      it "counts them and gives their notes" do
        lost = Fabricate(:upload, user: user).tap(&:destroy!)
        create(
          "project",
          {
            "method" => "images",
            "images" => [
              { "upload_id" => upload.id, "note" => "Reeds" },
              { "upload_id" => lost.id, "note" => " Fog " },
            ],
            "alternates" => [{ "upload_id" => (lost.id + 1).to_s, "note" => "" }],
            # Not shown while the project is a set of images.
            "pdf_upload_id" => lost.id + 2,
            # The form draws this one again.
            "hang_image_upload_id" => lost.id + 3,
            "fields" => {
              "project_description" => "![a](#{upload.short_url}) ![b](#{lost.short_url})",
            },
          },
        )
        expect(all_missing_files).to eq(["count" => 3, "notes" => ["Fog"]])
      end

      it "counts the files that a form shows one of" do
        project = { "pdf_upload_id" => 9_000_001, "representative_image_upload_id" => 9_000_002 }
        images = [{ "upload_id" => 9_000_003, "note" => "Not chosen" }]
        create("project", { **project, "method" => "pdf", "images" => images })
        create("project", { **project, "method" => "url" })
        create("image", { "metadata_screenshot_upload_id" => 9_000_004 })
        expect(all_missing_files).to eq(
          [{ "count" => 1, "notes" => [] }, { "count" => 1, "notes" => [] }] +
            [{ "count" => 2, "notes" => [] }],
        )
      end

      it "counts the photographs of a draft in the oldest shape" do
        create(
          "image",
          {
            "main_upload_id" => 9_000_001,
            "additional_images" => [{ "upload_id" => 9_000_002, "note" => "Fog" }],
          },
        )
        expect(all_missing_files).to eq([{ "count" => 2, "notes" => ["Fog"] }])
      end

      it "counts a file that isn't there for this member" do
        photograph = Fabricate(:upload, user: other_user)
        create("image", { "images" => [{ "upload_id" => photograph.id, "note" => "Fog" }] })
        expect(all_missing_files).to eq([{ "count" => 1, "notes" => ["Fog"] }])

        UserUpload.create!(upload: photograph, user: user)
        expect(all_missing_files).to eq([nil])
      end

      it "counts nothing where a number should be and isn't" do
        data = { "metadata_screenshot_upload_id" => [upload.id] }
        create("image", { **data, "images" => [{ "upload_id" => { "id" => 1 }, "note" => "" }] })
        expect(all_missing_files).to eq([nil])
      end

      it "says nothing when they are all there" do
        data = {
          "images" => [{ "upload_id" => upload.id, "note" => "" }],
          "metadata_screenshot_upload_id" => nil,
          "fields" => {
            "feedback_requested" => "![a](#{upload.short_url})",
          },
        }
        create("image", data)
        expect(all_missing_files).to eq([nil])
      end
    end
  end

  describe "PUT #update" do
    let!(:draft) do
      DiscourseNpnSubmissions::DraftStore.create(user, submission_type: "image", title: "Reeds")
    end

    def save_again
      sign_in(user)
      put "/npn-submissions/drafts/#{draft.id}.json",
          params: {
            submission_type: "image",
            title: "Reeds and ice",
          }
    end

    it "keeps the words as a new draft when the draft was discarded in another tab" do
      draft.destroy!
      save_again

      expect(response.status).to eq(200)
      kept = DiscourseNpnSubmissions::DraftStore.list(user).sole
      expect(kept).to have_attributes(title: "Reeds and ice")
      expect(response.parsed_body["submission"]["id"]).to eq(kept.id)
      expect(response.parsed_body["kept_both"]).to eq(false)
    end

    it "refuses the words of someone who was signed in before" do
      sign_in(user)
      expect do
        put "/npn-submissions/drafts/#{draft.id}.json", params: { user_id: 0, title: "Theirs" }
        expect(response.status).to eq(403)
        post "/npn-submissions/drafts.json",
             params: {
               user_id: Fabricate(:user).id,
               submission_type: "image",
               title: "Theirs",
             }
        expect(response.status).to eq(403)
      end.not_to change { [draft.reload.title, DiscourseNpnSubmissions::Submission.count] }
    end

    it "keeps both versions when the draft was changed on another device" do
      sign_in(user)
      get "/npn-submissions/drafts.json"
      seen_at = response.parsed_body["drafts"].sole["updated_at"]

      save = ->(form_key, title) do
        put "/npn-submissions/drafts/#{draft.id}.json",
            params: {
              submission_type: "image",
              title: title,
              data: {
                fields: {
                  about: title,
                },
              },
              form_key: form_key,
              seen_at: seen_at,
            },
            as: :json
        response.parsed_body
      end

      expect(save.call("phone", "Reeds and ice")).to include("kept_both" => false)
      second = save.call("desk", "Reeds at dawn")
      expect(second["kept_both"]).to eq(true)
      expect(second["submission"]["id"]).not_to eq(draft.id)
      expect(DiscourseNpnSubmissions::DraftStore.list(user).pluck(:title)).to contain_exactly(
        "Reeds and ice",
        "Reeds at dawn",
      )
    end

    it "leaves a draft alone once it was sent" do
      draft.update!(status: "submitted")
      save_again

      expect(response.status).to eq(404)
      expect(DiscourseNpnSubmissions::Submission.sole.title).to eq("Reeds")
    end

    it "makes nothing of another user's draft" do
      draft.update!(user: other_user)
      save_again

      expect(response.status).to eq(404)
      expect(DiscourseNpnSubmissions::Submission.sole.title).to eq("Reeds")
    end
  end
end
