# frozen_string_literal: true

describe "NPN submissions | the photograph form with the keyboard" do
  fab!(:member) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = Group::AUTO_GROUPS[:trust_level_0].to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    sign_in(member)
  end

  %w[new classic].each do |form|
    it "shows an outline on a line that folds out (#{form})" do
      visit "/submit?type=image&form=#{form}"
      line = find(".npn-image-form details:not(.select-kit) > summary", match: :first)
      line.execute_script("this.focus()")
      expect(line.evaluate_script("this.matches(':focus-visible')")).to eq(true)
      expect(line.evaluate_script("getComputedStyle(this).outlineStyle")).to eq("solid")
    end
  end
end
