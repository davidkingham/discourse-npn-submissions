# frozen_string_literal: true

require "rails_helper"

describe DiscourseNpnSubmissions::WeeklyChallengeInfo do
  let(:api_url) { "https://npn.example.com/wp-json/wp/v2/pages/42" }

  before do
    SiteSetting.npn_submissions_weekly_challenge_cache_minutes = 30
    SiteSetting.npn_submissions_weekly_challenge_api_url = api_url
    described_class.clear_cache
  end

  after { described_class.clear_cache }

  def stub_json(body, status: 200)
    stub_request(:get, api_url).to_return(
      status: status,
      body: body.is_a?(String) ? body : body.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
  end

  describe ".image_limits" do
    before do
      SiteSetting.npn_submissions_image_set_challenge_ids = "1300|1301"
      SiteSetting.npn_submissions_image_set_min_images = 3
      SiteSetting.npn_submissions_image_set_max_images = 10
    end

    it "returns the set limits for a listed challenge" do
      expect(described_class.image_limits({ id: 1300, title: "Year in Review" })).to eq(
        { min: 3, max: 10 },
      )
    end

    it "returns nil for a challenge that is not listed" do
      expect(described_class.image_limits({ id: 1299, title: "Quiet Geometry" })).to be_nil
    end

    it "returns nil when there is no challenge or no id" do
      expect(described_class.image_limits(nil)).to be_nil
      expect(described_class.image_limits({})).to be_nil
    end

    it "never lets the maximum fall below the minimum" do
      SiteSetting.npn_submissions_image_set_max_images = 2
      expect(described_class.image_limits({ id: 1301 })).to eq({ min: 3, max: 3 })
    end
  end

  describe ".between_challenges?" do
    let(:registry_class) { Struct.new(:current) }
    let(:challenge_class) do
      Struct.new(
        :title,
        :wordpress_challenge_id,
        :starts_at,
        :ends_at,
        :description,
        :url,
        keyword_init: true,
      )
    end

    def registry_with(challenge)
      registry_class.new(challenge)
    end

    def challenge(ends_at:)
      challenge_class.new(
        title: "Year in Review",
        wordpress_challenge_id: "1300",
        starts_at: 2.weeks.ago,
        ends_at: ends_at,
      )
    end

    it "is true when the latest challenge has ended and no new one has started" do
      allow(described_class).to receive(:forum_registry).and_return(
        registry_with(challenge(ends_at: 1.day.ago)),
      )

      expect(described_class.between_challenges?).to be true
      expect(described_class.current).to be_nil
    end

    it "is false while the current challenge is running" do
      allow(described_class).to receive(:forum_registry).and_return(
        registry_with(challenge(ends_at: 2.days.from_now)),
      )

      expect(described_class.between_challenges?).to be false
      expect(described_class.current[:title]).to eq("Year in Review")
    end

    it "is false without the forum's list" do
      allow(described_class).to receive(:forum_registry).and_return(nil)
      expect(described_class.between_challenges?).to be false
    end
  end

  describe ".current" do
    it "returns nil when no API URL is configured" do
      SiteSetting.npn_submissions_weekly_challenge_api_url = ""
      expect(described_class.current).to be_nil
    end

    it "maps the ACF-in-REST shape (acf.wc_*) and link" do
      stub_json(
        {
          link: "https://npn.example.com/current-weekly-challenge/",
          acf: {
            wc_title: "Quiet Geometry",
            wc_dates: "May 20–26, 2026",
            wc_description: "Explore shape, structure, repetition, and visual rhythm in nature.",
          },
        },
      )

      result = described_class.current
      expect(result[:title]).to eq("Quiet Geometry")
      expect(result[:dates]).to eq("May 20–26, 2026")
      expect(result[:description]).to eq(
        "Explore shape, structure, repetition, and visual rhythm in nature.",
      )
      expect(result[:url]).to eq("https://npn.example.com/current-weekly-challenge/")
    end

    it "maps a flat wc_* shape with a url field" do
      stub_json(
        {
          wc_title: "Quiet Geometry",
          wc_dates: "May 20–26, 2026",
          wc_description: "Shapes.",
          url: "https://npn.example.com/c/",
        },
      )

      result = described_class.current
      expect(result[:title]).to eq("Quiet Geometry")
      expect(result[:url]).to eq("https://npn.example.com/c/")
    end

    it "passes through an already-normalized shape" do
      stub_json(
        { title: "Quiet Geometry", dates: "May 20–26", description: "x", url: "https://e.com/c" },
      )
      expect(described_class.current[:title]).to eq("Quiet Geometry")
    end

    it "uses the first entry of a collection (array) response" do
      stub_json([{ acf: { wc_title: "First" } }, { acf: { wc_title: "Second" } }])
      expect(described_class.current[:title]).to eq("First")
    end

    it "extracts the WordPress post id when present" do
      stub_json([{ id: 1241, link: "https://e.com/c", acf: { wc_title: "T" } }])
      expect(described_class.current[:id]).to eq(1241)
    end

    it "omits the WordPress post id when absent or non-positive" do
      stub_json([{ link: "https://e.com/c", acf: { wc_title: "T" } }])
      expect(described_class.current.key?(:id)).to be true
      expect(described_class.current[:id]).to be_nil
    end

    it "maps the production weekly-challenge CPT shape (array + acf + link)" do
      # Mirrors GET /wp-json/wp/v2/weekly-challenge?per_page=1&orderby=date&order=desc
      stub_json(
        [
          {
            link: "https://www.naturephotographers.network/weekly-challenge/quiet-geometry/",
            acf: {
              wc_title: "Quiet Geometry",
              wc_dates: "May 20–26, 2026",
              wc_description: "Explore shape, structure, repetition, and visual rhythm in nature.",
            },
          },
        ],
      )

      result = described_class.current
      expect(result[:title]).to eq("Quiet Geometry")
      expect(result[:dates]).to eq("May 20–26, 2026")
      expect(result[:description]).to eq(
        "Explore shape, structure, repetition, and visual rhythm in nature.",
      )
      expect(result[:url]).to eq(
        "https://www.naturephotographers.network/weekly-challenge/quiet-geometry/",
      )
    end

    it "returns nil for an empty collection (no published challenge yet)" do
      stub_json([])
      expect(described_class.current).to be_nil
    end

    it "reuses the cached response without re-fetching" do
      stub = stub_json({ acf: { wc_title: "Cached" } })

      described_class.current
      described_class.current

      expect(stub).to have_been_requested.once
    end

    it "strips HTML tags and decodes entities" do
      stub_json({ acf: { wc_title: "<b>Quiet</b> &amp; Bold", wc_dates: "May&nbsp;20" } })

      result = described_class.current
      expect(result[:title]).to eq("Quiet & Bold")
      expect(result[:dates]).to eq("May 20")
    end

    it "length-caps overly long fields" do
      stub_json({ acf: { wc_title: "x" * 500 } })
      expect(described_class.current[:title].length).to be <= described_class::MAX_TITLE + 1
    end

    it "returns nil when the response has no usable title" do
      stub_json({ acf: { wc_dates: "May 20" } })
      expect(described_class.current).to be_nil
    end

    it "ignores a non-http challenge URL but keeps the rest" do
      stub_json({ acf: { wc_title: "Quiet Geometry" }, link: "javascript:alert(1)" })
      result = described_class.current
      expect(result[:title]).to eq("Quiet Geometry")
      expect(result[:url]).to be_nil
    end

    context "when the fetch fails" do
      it "falls back to the last successful fetch" do
        stub_json({ acf: { wc_title: "Good Week" } })
        expect(described_class.current[:title]).to eq("Good Week")

        # Expire only the short-lived cache entry, keeping last-known-good.
        Discourse.cache.delete(described_class::PRIMARY_KEY)
        stub_request(:get, api_url).to_return(status: 500)

        expect(described_class.current[:title]).to eq("Good Week")
      end

      it "returns nil on a failed fetch with no prior success" do
        stub_request(:get, api_url).to_return(status: 500)
        expect(described_class.current).to be_nil
      end

      it "returns nil and does not raise on malformed JSON" do
        stub_json("not valid json{", status: 200)
        expect(described_class.current).to be_nil
      end

      it "returns nil and does not raise on a connection timeout" do
        stub_request(:get, api_url).to_timeout
        expect(described_class.current).to be_nil
      end
    end
  end

  describe "reading the forum's own list" do
    # Inside the fixture challenge's week, so it is the running challenge (once
    # it has ended, the week counts as one with no challenge).
    before { freeze_time Time.utc(2026, 12, 10) }

    let(:challenge_class) do
      Struct.new(:wordpress_challenge_id, :title, :starts_at, :ends_at, :url, :description)
    end

    let(:challenge) do
      challenge_class.new(
        "21785",
        "Winter Light",
        Time.utc(2026, 12, 6, 8),
        Time.utc(2026, 12, 13, 8),
        "https://npn.example.com/weekly-challenge/",
        "Photograph the distinctive light of early winter.",
      )
    end

    def stub_registry(current)
      registry = Module.new
      registry.define_singleton_method(:current) do
        current.respond_to?(:call) ? current.call : current
      end
      allow(described_class).to receive(:forum_registry).and_return(registry)
    end

    it "is skipped when the weekly challenge plugin is not installed" do
      expect(described_class.forum_registry).to be_nil
    end

    it "returns the forum's current challenge in the normalized shape" do
      stub_registry(challenge)

      expect(described_class.current).to eq(
        id: 21_785,
        title: "Winter Light",
        dates: "12/6/26 - 12/12/26",
        description: "Photograph the distinctive light of early winter.",
        url: "https://npn.example.com/weekly-challenge/",
      )
    end

    it "does not call the HTTP endpoint when the forum's list answers" do
      stub_registry(challenge)

      described_class.current

      expect(WebMock).not_to have_requested(:get, api_url)
    end

    it "works with the API URL setting blank" do
      SiteSetting.npn_submissions_weekly_challenge_api_url = ""
      stub_registry(challenge)

      expect(described_class.current[:id]).to eq(21_785)
    end

    it "writes a seven-day range when the challenge has no end" do
      challenge.ends_at = nil
      stub_registry(challenge)

      expect(described_class.current[:dates]).to eq("12/6/26 - 12/12/26")
    end

    it "reads the dates in Pacific time across a year boundary" do
      challenge.starts_at = Time.utc(2026, 12, 27, 8)
      challenge.ends_at = Time.utc(2027, 1, 3, 8)
      stub_registry(challenge)

      expect(described_class.current[:dates]).to eq("12/27/26 - 1/2/27")
    end

    it "leaves the id and url nil when the list has none" do
      challenge.wordpress_challenge_id = nil
      challenge.url = nil
      stub_registry(challenge)

      result = described_class.current
      expect(result[:id]).to be_nil
      expect(result[:url]).to be_nil
      expect(result[:title]).to eq("Winter Light")
    end

    it "falls back to the HTTP endpoint when no challenge has started" do
      stub_registry(nil)
      stub_json([{ id: 1241, acf: { wc_title: "From HTTP" } }])

      expect(described_class.current[:title]).to eq("From HTTP")
    end

    it "falls back to the HTTP endpoint when the forum's list raises" do
      stub_registry(-> { raise "boom" })
      stub_json([{ id: 1241, acf: { wc_title: "From HTTP" } }])

      expect { described_class.current }.not_to raise_error
      expect(described_class.current[:title]).to eq("From HTTP")
    end

    it "returns nil without raising when both sources are unavailable" do
      SiteSetting.npn_submissions_weekly_challenge_api_url = ""
      stub_registry(-> { raise "boom" })

      expect(described_class.current).to be_nil
    end
  end

  describe ".clear_cache" do
    it "forces the next call to re-fetch" do
      stub_json({ acf: { wc_title: "First" } })
      expect(described_class.current[:title]).to eq("First")

      described_class.clear_cache
      stub_request(:get, api_url).to_return(
        status: 200,
        body: { acf: { wc_title: "Second" } }.to_json,
        headers: {
          "Content-Type" => "application/json",
        },
      )

      # A fresh value (not the cached "First") proves the cache was dropped; two
      # total requests confirm the second call re-fetched rather than served cache.
      expect(described_class.current[:title]).to eq("Second")
      expect(a_request(:get, api_url)).to have_been_made.twice
    end
  end
end
