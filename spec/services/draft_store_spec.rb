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
