# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::TagSuggester do
  let(:candidates) { %w[birds black-and-white landscape wildlife] }

  describe ".parse" do
    it "keeps only allowed tags, in the model's order, with their real spelling" do
      expect(described_class.parse('["Wildlife", "birds", "dragons"]', candidates)).to eq(
        %w[wildlife birds],
      )
    end

    it "reads a JSON array wrapped in other text" do
      expect(described_class.parse("Sure!\n[\"landscape\"]\n", candidates)).to eq(["landscape"])
    end

    it "falls back to a comma or line separated list" do
      expect(described_class.parse("#birds, wildlife\nlandscape", candidates)).to eq(
        %w[birds wildlife landscape],
      )
    end

    it "drops duplicates and caps the number of suggestions" do
      SiteSetting.npn_submissions_ai_tag_suggestions_max = 2
      expect(described_class.parse('["birds","birds","wildlife","landscape"]', candidates)).to eq(
        %w[birds wildlife],
      )
    end

    it "returns nothing for an empty or unusable reply" do
      expect(described_class.parse("[]", candidates)).to eq([])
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
    it "is false while the setting is off" do
      SiteSetting.npn_submissions_ai_tag_suggestions_enabled = false
      expect(described_class.available?).to eq(false)
    end
  end
end
