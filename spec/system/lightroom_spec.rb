# frozen_string_literal: true

# "Send to NPN" in Lightroom, from the open form to the photograph in it.
describe "NPN submissions | a photograph from Lightroom" do
  fab!(:group)
  fab!(:member) { Fabricate(:user, groups: [group]) }
  fab!(:category)
  fab!(:tag) { Fabricate(:tag, name: "black-and-white") }
  fab!(:tag_group) { Fabricate(:tag_group, name: "Descriptive", tags: [tag]) }

  let(:code) { SecureRandom.hex(32) }

  before do
    SiteSetting.tagging_enabled = true
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_lightroom_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    SiteSetting.npn_submissions_descriptive_tag_group = tag_group.name
    SiteSetting.authorized_extensions = "jpg|jpeg"
    sign_in(member)
  end

  # As Lightroom does it: a request of its own, with no session.
  def send_from_lightroom
    uri =
      URI(
        "#{Capybara.current_session.server.base_url}/npn-submissions/lightroom/#{code}/photograph.json",
      )
    request = Net::HTTP::Post.new(uri)
    photograph = File.open(File.expand_path("../fixtures/images/srgb.jpg", __dir__), "rb")
    request.set_form(
      [
        %w[title Heron],
        ["keywords", "Black and White, Utah"],
        ["file", photograph, { filename: "heron.jpg", content_type: "image/jpeg" }],
      ],
      "multipart/form-data",
    )
    Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  ensure
    photograph&.close
  end

  %w[new classic].each do |form|
    it "fills the #{form} form" do
      visit "/submit?type=image&form=#{form}&lightroom=#{code}"
      expect(page).to have_css(".npn-image-form__notice--info", text: "Lightroom")

      expect(send_from_lightroom.code).to eq("200")

      expect(page).to have_css("#npn-images-field img")
      expect(page).to have_field("npn-title", with: "Heron")
      expect(page).to have_css("#npn-tags-field", text: "black-and-white")
      expect(page).to have_no_css(".npn-image-form__notice--info")
      expect(page).to have_no_current_path(/lightroom=/, url: true)
      expect(member.uploads.count).to eq(1)
    end
  end
end
