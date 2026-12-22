# frozen_string_literal: true

# Opens every form this plugin adds. A core change that breaks one leaves it
# blank or half drawn, so each check waits for the form and its submit button.
describe "NPN submissions | every form opens" do
  fab!(:admin)
  fab!(:group)
  fab!(:member) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)

  before do
    SiteSetting.tagging_enabled = true
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    SiteSetting.npn_submissions_project_category_id = category.id.to_s
    SiteSetting.npn_submissions_introduction_category_id = category.id.to_s
    SiteSetting.npn_submissions_new_member_image_category_id = category.id.to_s
    SiteSetting.npn_submissions_help_category_id = category.id.to_s
    group.add(member)
    sign_in(member)
  end

  def expect_form(selector)
    expect(page).to have_css(selector)
    expect(page).to have_css("#{selector} button.btn-primary")
  end

  it "opens the chooser" do
    visit "/submit"
    expect(page).to have_css(".npn-chooser__card", minimum: 3)
  end

  {
    "the photo form" => ["image&form=new", ".npn-photo-form"],
    "the classic image form" => ["image&form=classic", ".npn-image-form:not(.npn-photo-form)"],
    "the weekly challenge form" => ["weekly_challenge&form=new", ".npn-photo-form"],
    "the project form" => ["project", ".npn-project-form"],
    "the introduction form" => ["introduction", ".npn-introduction-form"],
    "the new member image form" => ["new_member_image", ".npn-new-member-image-form"],
    "the help form" => ["help", ".npn-help-form"],
  }.each do |name, (query, selector)|
    it "opens #{name}" do
      visit "/submit?type=#{query}"
      expect_form(selector)
    end
  end

  it "opens profile setup" do
    visit "/setup"
    expect_form(".npn-setup-form")
  end

  it "shows signed-out visitors the guest notice" do
    using_session("guest") do
      visit "/submit"
      expect(page).to have_css(".npn-guest-notice")
    end
  end

  it "opens the admin submissions list" do
    sign_in(admin)
    visit "/admin/plugins/npn-submissions"
    expect(page).to have_css(".npn-submissions-admin__dashboard")
  end
end
