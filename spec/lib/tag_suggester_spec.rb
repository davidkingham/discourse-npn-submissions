# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::TagSuggester do
  let(:candidates) { %w[birds black-and-white landscape wildlife] }
  let(:service) { "http://172.17.0.1:8765" }

  describe ".parse" do
    it "keeps only allowed tags, in the suggester's order, with their real spelling" do
      expect(described_class.parse(%w[Wildlife birds dragons], candidates)).to eq(
        %w[wildlife birds],
      )
    end

    it "drops duplicates and caps the number of suggestions" do
      SiteSetting.npn_submissions_ai_tag_suggestions_max = 2
      expect(described_class.parse(%w[birds birds wildlife landscape], candidates)).to eq(
        %w[birds wildlife],
      )
    end

    it "returns nothing for an empty or unusable answer" do
      expect(described_class.parse([], candidates)).to eq([])
      expect(described_class.parse(nil, candidates)).to eq([])
    end
  end

  describe ".candidate_tags" do
    before { SiteSetting.tagging_enabled = true }

    it "uses the descriptive tag group and leaves out tags the server applies" do
      birds = Fabricate(:tag, name: "birds")
      weekly = Fabricate(:tag, name: "weekly-challenge")
      Fabricate(:tag, name: "outside-group")
      Fabricate(:tag_group, name: "Descriptive", tags: [birds, weekly])
      SiteSetting.npn_submissions_descriptive_tag_group = "Descriptive"
      SiteSetting.npn_submissions_weekly_challenge_tag = "weekly-challenge"

      expect(described_class.candidate_tags).to eq(["birds"])
    end

    it "uses the most-used tags when no tag group is set" do
      Fabricate(:tag, name: "used", public_topic_count: 4)
      Fabricate(:tag, name: "unused", public_topic_count: 0)

      expect(described_class.candidate_tags).to eq(["used"])
    end
  end

  describe ".available?" do
    it "needs the setting on and a suggester address" do
      SiteSetting.npn_submissions_ai_tag_suggestions_enabled = true
      SiteSetting.npn_submissions_tag_suggester_url = ""
      expect(described_class.available?).to eq(false)

      SiteSetting.npn_submissions_tag_suggester_url = "ftp://nope"
      expect(described_class.available?).to eq(false)

      SiteSetting.npn_submissions_tag_suggester_url = service
      expect(described_class.available?).to eq(true)

      SiteSetting.npn_submissions_ai_tag_suggestions_enabled = false
      expect(described_class.available?).to eq(false)
    end
  end

  describe ".image_bytes" do
    fab!(:upload)
    let(:path) { file_from_fixtures("logo.png").path }
    let(:store) { stub(external?: true) }

    before { Discourse.stubs(:store).returns(store) }

    it "reads the cached path an external store hands back" do
      store.stubs(:download).with(upload).returns(path)
      expect(described_class.image_bytes(upload)).to eq(File.binread(path))
    end

    it "reads an open file from stores that hand one back" do
      store.stubs(:download).with(upload).returns(File.open(path))
      expect(described_class.image_bytes(upload)).to eq(File.binread(path))
    end

    it "reads a local upload from disk" do
      store.stubs(:external?).returns(false)
      store.stubs(:path_for).with(upload).returns(path)
      expect(described_class.image_bytes(upload)).to eq(File.binread(path))
    end

    it "is nil when the download fails" do
      store.stubs(:download).with(upload).returns(nil)
      expect(described_class.image_bytes(upload)).to be_nil
    end
  end

  describe ".suggest" do
    fab!(:upload)

    before do
      SiteSetting.tagging_enabled = true
      SiteSetting.npn_submissions_ai_tag_suggestions_enabled = true
      SiteSetting.npn_submissions_tag_suggester_url = service
      Fabricate(:tag, name: "birds", public_topic_count: 3)
      Fabricate(:tag, name: "wildlife", public_topic_count: 2)
      described_class.stubs(:image_bytes).returns("jpeg bytes")
    end

    it "sends the photograph to the suggester and keeps only existing tags" do
      stub =
        stub_request(:post, "#{service}/suggest").with(body: "jpeg bytes").to_return(
          status: 200,
          body: { tags: %w[birds made-up wildlife] }.to_json,
        )

      expect(described_class.suggest(upload: upload)).to eq(%w[birds wildlife])
      expect(stub).to have_been_requested
    end

    it "is unavailable when the suggester errors or can't be reached" do
      stub_request(:post, "#{service}/suggest").to_return(status: 500)
      expect { described_class.suggest(upload: upload) }.to raise_error(
        described_class::Unavailable,
      )

      stub_request(:post, "#{service}/suggest").to_timeout
      expect { described_class.suggest(upload: upload) }.to raise_error(
        described_class::Unavailable,
      )
    end

    it "is unavailable when the photograph can't be read" do
      described_class.stubs(:image_bytes).returns(nil)
      expect { described_class.suggest(upload: upload) }.to raise_error(
        described_class::Unavailable,
      )
    end
  end
end
