# frozen_string_literal: true

# The rich editor has fields of its own inside the text, such as the description
# of a photograph. They aren't the member's text.
describe "NPN submissions | fields inside the text of a form" do
  fab!(:group)
  fab!(:member) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)

  let(:editor) { ".npn-field__editor .ProseMirror" }

  before do
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_help_category_id = category.id.to_s
    group.add(member)
    member.user_option.update!(composition_mode: UserOption.composition_mode_types[:rich])
    sign_in(member)

    visit "/submit?type=help"
    fill_in "npn-title", with: "Frost on the reeds"
    find(editor).click
  end

  def submit
    find(".npn-image-form__actions .btn-primary").click
    expect(page).to have_css(".topic-post")
    Topic.last.first_post.raw
  end

  it "keeps the text when a photograph in it gets a description" do
    page.send_keys("Is it too bright?", :enter)
    attach_file(file_from_fixtures("logo.jpg").path) do
      find(".npn-field__format-toggle").click
      find(".npn-field__editor .npn-upload").click
    end
    find("#{editor} img[src*='/uploads/']").click
    find(".image-alt-text-input__display").click
    find(".image-alt-text-input__field:focus").fill_in(with: "Frosted reeds")
    find("#npn-title").click
    expect(page).to have_css("#{editor} img[alt='Frosted reeds']")
    expect(page).to have_css(editor, text: "Is it too bright?")

    words = %r{Is it too bright\?\s+!\[Frosted reeds\|\d+x\d+\]\(upload://\w+\.\w+\)}
    try_until_success(timeout: 10) do
      draft = DiscourseNpnSubmissions::Submission.find_by(user: member)
      expect(draft&.data&.dig("fields", "description")).to match(words)
    end
    expect(submit).to match(words)
  end

  it "keeps the text when a code block gets a language" do
    page.send_keys("My page:", :enter, "```", "puts 1")
    find("#{editor} .code-language-select").select("ruby")
    expect(submit).to include("My page:\n\n```ruby\nputs 1\n```")
  end
end
