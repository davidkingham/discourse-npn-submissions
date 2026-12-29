# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::DraftStore do
  fab!(:user)
  fab!(:other_user, :user)

  describe "owner CRUD" do
    it "creates, lists, updates and deletes the user's own draft" do
      draft =
        described_class.create(
          user,
          submission_type: "image",
          title: "First draft",
          data: {
            "description" => "hello",
          },
        )

      expect(draft).to be_persisted
      expect(draft.status).to eq("draft")
      expect(described_class.list(user)).to include(draft)

      updated = described_class.save(user, draft.id, { title: "Renamed" })
      expect(updated.title).to eq("Renamed")

      described_class.destroy(user, draft.id)
      expect(DiscourseNpnSubmissions::Submission.where(id: draft.id)).to be_empty
    end

    it "supports multiple drafts per user" do
      described_class.create(user, submission_type: "image", title: "A")
      described_class.create(user, submission_type: "image", title: "B")
      expect(described_class.list(user).count).to eq(2)
    end
  end

  describe "one draft open in two forms" do
    let(:draft) { save("desk", nil, "Reeds") }

    # `seen` is the draft as the form opened it.
    def save(form, id, words, seen: nil, **attrs)
      described_class.save(
        user,
        id,
        { submission_type: "image", title: "Frost", data: { "text" => words }, **attrs },
        form_key: form,
        seen_at: seen&.updated_at&.as_json,
      )
    end

    def kept
      described_class.list(user).map { |d| d.data["text"] }
    end

    def reopened
      DiscourseNpnSubmissions::Submission.find(draft.id)
    end

    it "lets a form that opened the draft write on in it" do
      expect(save("phone", draft.id, "Reeds and ice", seen: reopened).id).to eq(draft.id)
      expect(save("phone", draft.id, "Reeds, ice and fog", seen: draft).id).to eq(draft.id)
      expect(kept).to contain_exactly("Reeds, ice and fog")
    end

    it "keeps both when the draft was changed after the form saw it" do
      save("phone", draft.id, "Reeds and ice", seen: reopened)
      second = save("desk", draft.id, "Reeds at dawn", seen: draft)

      expect(second.id).not_to eq(draft.id)
      expect(kept).to contain_exactly("Reeds and ice", "Reeds at dawn")

      # Each goes on with its own.
      save("phone", draft.id, "Reeds, ice and fog")
      save("desk", second.id, "Reeds at first light")
      expect(kept).to contain_exactly("Reeds, ice and fog", "Reeds at first light")
    end

    it "keeps both when the other form still writes in the draft it began" do
      opened = reopened
      save("desk", draft.id, "Reeds at dawn")
      save("phone", draft.id, "Reeds and ice", seen: opened)
      expect(kept).to contain_exactly("Reeds at dawn", "Reeds and ice")
    end

    it "makes one second draft when the form never heard of it" do
      save("phone", draft.id, "Reeds and ice", seen: reopened)
      2.times { save("desk", draft.id, "Reeds at dawn", seen: draft) }
      save("desk", draft.id, "Reeds at first light", seen: draft)
      expect(kept).to contain_exactly("Reeds and ice", "Reeds at first light")
    end

    it "makes one draft when the answer to its first save was lost" do
      2.times { save("desk", nil, "Reeds") }
      save("desk", nil, "Reeds at dawn")
      expect(kept).to contain_exactly("Reeds at dawn")
    end

    it "takes no saved draft for its own words' second version when they are the same" do
      save("phone", draft.id, "Reeds and ice", seen: reopened)
      expect(save("desk", draft.id, "Reeds and ice", seen: draft).id).to eq(draft.id)
      expect(kept).to contain_exactly("Reeds and ice")
    end

    it "leaves the draft to the form that wrote it when another only opened it" do
      expect { save("phone", draft.id, "Reeds", seen: reopened) }.not_to change {
        reopened.attributes
      }
    end

    it "never brings back a draft that was submitted" do
      save("phone", draft.id, "Reeds and ice", seen: reopened)
      reopened.update!(status: "submitted")

      %w[desk phone].each do |form|
        expect { save(form, draft.id, "Reeds at dawn", seen: draft) }.to raise_error(
          ActiveRecord::RecordNotFound,
        )
      end
      # Its answer was lost, so the form doesn't know the draft.
      expect { save("phone", nil, "Reeds and ice") }.to raise_error(ActiveRecord::RecordNotFound)
      expect(DiscourseNpnSubmissions::Submission.sole.data["text"]).to eq("Reeds and ice")
    end

    it "makes a new draft of what is written in a discarded one, once" do
      described_class.destroy(user, draft.id)
      2.times { save("desk", draft.id, "Reeds at dawn") }
      expect(kept).to contain_exactly("Reeds at dawn")
    end

    it "knows its draft by a short key" do
      2.times { save("x" * 200, nil, "Reeds") }
      expect(described_class.list(user).sole.data["saved_by"]).to eq("x" * 64)
    end

    it "keeps to the user's own drafts" do
      described_class.save(
        other_user,
        nil,
        { submission_type: "image", data: { "text" => "Theirs" } },
        form_key: "desk",
      )
      save("desk", nil, "Reeds")
      expect(kept).to contain_exactly("Reeds")
      expect(described_class.list(other_user).sole.data["text"]).to eq("Theirs")
    end

    # A page that was open before the forum was updated.
    it "takes a save without a key as it always did, and notices it later" do
      save(nil, draft.id, "Reeds and ice")
      expect(kept).to contain_exactly("Reeds and ice")

      save("desk", draft.id, "Reeds at dawn")
      expect(kept).to contain_exactly("Reeds and ice", "Reeds at dawn")
    end
  end

  describe "the files of the drafts" do
    fab!(:photograph) { image("red") }

    def image(color)
      Fabricate(:image_upload, user: user, color: color, created_at: 5.days.ago).reload
    end

    def file(extension)
      Fabricate(:upload, user: user, extension: extension, created_at: 5.days.ago)
    end

    def draft(type, data, owner: user)
      described_class.create(owner, submission_type: type, data: data)
    end

    def clean_up
      Jobs::CleanUpUploads.new.tap(&:reset_last_cleanup!).execute(nil)
    end

    def there?(upload)
      Upload.exists?(upload.id)
    end

    before { SiteSetting.clean_up_uploads = true }

    it "keeps a photograph until its draft is discarded" do
      unused = image("blue")
      kept = draft("image", { "images" => [{ "upload_id" => photograph.id, "note" => "" }] })
      clean_up
      expect(there?(photograph)).to eq(true)
      expect(there?(unused)).to eq(false)

      described_class.destroy(user, kept.id)
      clean_up
      expect(there?(photograph)).to eq(false)
    end

    it "lets go of a photograph that was taken out of the draft" do
      kept = draft("help", { "images" => [{ "upload_id" => photograph.id, "note" => "" }] })
      described_class.save(user, kept.id, { data: { "images" => [] } })
      clean_up
      expect(there?(photograph)).to eq(false)
    end

    it "keeps every file of a project" do
      files = %w[blue green white black gray pink].map { |color| image(color) } << file("pdf")
      first, second, alternate, hang, order, cover, pdf = files
      draft(
        "project",
        {
          "images" => [{ "upload_id" => first.id }, { "upload_id" => second.id.to_s }],
          "alternates" => [{ "upload_id" => alternate.id, "note" => "Softer light" }],
          "hang_image_upload_id" => hang.id,
          "hang_order_image_upload_ids" => [order.id],
          "representative_image_upload_id" => cover.id,
          "pdf_upload_id" => pdf.id,
        },
      )
      clean_up
      expect(files).to all(satisfy { |upload| there?(upload) })
    end

    it "keeps a metadata screenshot, and the photographs of a draft in the oldest shape" do
      extra = image("blue")
      screenshot = image("green")
      draft(
        "weekly_challenge",
        {
          "main_upload_id" => photograph.id,
          "additional_images" => [{ "upload_id" => extra.id, "note" => "" }],
          "metadata_screenshot_upload_id" => screenshot.id,
        },
      )
      clean_up
      expect([photograph, extra, screenshot]).to all(satisfy { |upload| there?(upload) })
    end

    it "keeps the files in the text" do
      recording = file("m4a")
      by_address = image("green")
      in_a_note = image("blue")
      draft(
        "introduction",
        {
          "fields" => {
            "about" =>
              "Hello\n![reeds|690x460](#{photograph.short_url})\n![me|audio](#{recording.short_url})",
            "learning" => "<img src=\"#{by_address.url}\">",
          },
          "images" => [{ "upload_id" => nil, "note" => "![](#{in_a_note.short_url})" }],
        },
      )
      clean_up
      expect([photograph, recording, by_address, in_a_note]).to all(
        satisfy { |upload| there?(upload) },
      )
    end

    it "keeps them for a submission that failed, and not for one that was posted without them" do
      submission = draft("image", { "main_upload_id" => photograph.id })
      submission.update!(status: "failed")
      clean_up
      expect(there?(photograph)).to eq(true)

      submission.update!(status: "submitted")
      clean_up
      expect(there?(photograph)).to eq(false)
    end

    it "lets go of the files of a deleted account" do
      draft("image", { "main_upload_id" => photograph.id }, owner: other_user)
      UserDestroyer.new(Discourse.system_user).destroy(other_user)
      clean_up
      expect(there?(photograph)).to eq(false)
    end

    # One draft that can't be read would stop the clean-up of the whole forum.
    it "goes on when a draft holds something else in place of a file" do
      draft(
        "image",
        {
          "main_upload_id" => "9" * 30,
          "pdf_upload_id" => {
            "id" => 1,
          },
          "hang_order_image_upload_ids" => [nil, -1, "reeds", [2]],
          "images" => "reeds",
        },
      )
      draft("image", { "main_upload_id" => photograph.id })
      unused = image("blue")
      clean_up
      expect(there?(photograph)).to eq(true)
      expect(there?(unused)).to eq(false)
    end
  end

  describe "ownership enforcement" do
    it "does not let a user update another user's draft" do
      draft = described_class.create(other_user, submission_type: "image", title: "Theirs")

      expect { described_class.save(user, draft.id, { title: "Hacked" }) }.to raise_error(
        ActiveRecord::RecordNotFound,
      )
      expect(draft.reload.title).to eq("Theirs")
    end

    it "does not let a user delete another user's draft" do
      draft = described_class.create(other_user, submission_type: "image", title: "Theirs")

      expect { described_class.destroy(user, draft.id) }.to raise_error(
        ActiveRecord::RecordNotFound,
      )
      expect(draft.reload).to be_present
    end

    it "does not list another user's drafts" do
      described_class.create(other_user, submission_type: "image", title: "Theirs")
      expect(described_class.list(user)).to be_empty
    end
  end
end
