# frozen_string_literal: true

describe "NPN submissions | a form on a small phone" do
  fab!(:group)
  fab!(:member) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)
  fab!(:uploads) { Array.new(2) { Fabricate(:image_upload, user: member) } }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    group.add(member)
    member.user_option.update!(text_size_key: UserOption.text_sizes[:largest])
    DiscourseNpnSubmissions::DraftStore.create(
      member,
      submission_type: "weekly_challenge",
      title: "Frosted reeds",
      data: {
        images: uploads.map { |upload| { upload_id: upload.id } },
      },
    )
    sign_in(member)
  end

  def measure(selector, expression)
    page.evaluate_script("(e => #{expression})(document.querySelector('#{selector}'))")
  end

  it "keeps its longest button on the screen", mobile: true do
    resize_window(width: 320) do
      visit "/submit?type=weekly_challenge&form=new"
      expect(page).to have_css(".npn-image-form__draft-load")
      find(".npn-image-form__draft-load").click

      button = ".npn-image-form__start-new .btn"
      expect(page).to have_css(button)
      expect(measure(button, "e.getBoundingClientRect().right <= innerWidth")).to eq(true)
      expect(measure(button, "e.scrollWidth <= e.clientWidth")).to eq(true)
    end
  end

  it "leaves room for the label on the first photograph", mobile: true do
    visit "/submit?type=weekly_challenge&form=new"
    find(".npn-image-form__draft-load").click

    label = ".npn-image-form__main-badge"
    expect(page).to have_css(label, count: 1)
    expect(measure(label, "e.clientHeight >= parseFloat(getComputedStyle(e).fontSize)")).to eq(true)
  end
end
