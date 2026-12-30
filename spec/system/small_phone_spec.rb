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

  it "gives a note on a project's photograph a line of its own", mobile: true do
    member.user_option.update!(text_size_key: UserOption.text_sizes[:normal])
    SiteSetting.npn_submissions_project_category_id = category.id.to_s
    DiscourseNpnSubmissions::DraftStore.create(
      member,
      submission_type: "project",
      title: "A winter of reeds",
      data: {
        method: "images",
        images: uploads.map { |upload| { upload_id: upload.id } },
      },
    )

    [320, 390].each do |width|
      resize_window(width:) do
        visit "/submit?type=project"
        find(".npn-image-form__draft-load").click

        note = ".npn-image-form__note-input"
        expect(page).to have_css(note, count: 2)
        row_width = measure(".npn-image-form__image-row", "e.clientWidth")
        expect(measure(note, "e.clientWidth")).to be > row_width * 0.8

        # Safari on an iPhone zooms in on a field with smaller letters.
        expect(measure(note, "parseFloat(getComputedStyle(e).fontSize)")).to be >= 16
      end
    end
  end
end
