# frozen_string_literal: true

# Discourse loads the code of its rich editor on demand, and shows no box when
# that code is lost.
describe "NPN submissions | a form without the rich editor's code" do
  fab!(:group)
  fab!(:member) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)
  fab!(:upload) { Fabricate(:image_upload, user: member) }
  fab!(:tag)

  let(:plain_box) { ".npn-field__editor textarea.d-editor-input" }
  let(:note) { ".npn-field__plain-editor-note" }
  let(:words) { <<~MD.strip }
    Is the frost *too bright*?

    1. The reeds, like [here](https://example.com/reeds)
    2. The ice

    ![reeds|690x460](#{upload.short_url})
  MD

  before do
    SiteSetting.tagging_enabled = true
    SiteSetting.npn_submissions_enabled = true
    SiteSetting.npn_submissions_allowed_groups = group.id.to_s
    SiteSetting.npn_submissions_critique_category_id = category.id.to_s
    SiteSetting.npn_submissions_help_category_id = category.id.to_s
    group.add(member)
    member.user_option.update!(composition_mode: UserOption.composition_mode_types[:rich])
    sign_in(member)
  end

  def save_draft(type, fields, **data)
    DiscourseNpnSubmissions::DraftStore.create(
      member,
      submission_type: type,
      title: "Frost on the reeds",
      data: {
        fields:,
        **data,
      },
    )
  end

  # Every script of Discourse's own that the open page still asks for. The names
  # of the files change with each build. While a route is set, the browser
  # doesn't take them from its cache either.
  def lose_scripts
    scripts = %r{/assets/js/}
    page.driver.with_browser_page do |browser_page|
      browser_page.route(scripts, ->(route, _request) { route.abort })
      yield
    ensure
      browser_page.unroute(scripts)
    end
  end

  def open_form(query)
    page.execute_script(<<~JS, "/submit?type=#{query}")
      const link = document.createElement("a");
      link.href = arguments[0];
      document.querySelector("#main-outlet").append(link);
      link.click();
    JS
    find(".npn-image-form__draft-load").click
  end

  it "posts a photograph's draft from the plain boxes" do
    save_draft(
      "image",
      { feedback_requested: words },
      critique_style: "standard",
      feedback_focus: "both",
      tags: [tag.name],
      images: [{ upload_id: upload.id }],
    )
    visit "/about"
    lose_scripts do
      open_form("image&form=new")
      expect(page).to have_css(note, count: 1)
      box = find("#{plain_box}#npn-field-feedback_requested")
      expect(box.value).to eq(words)
      box.send_keys(%i[control end], "\n\nAnd the sky?")
      find(".npn-image-form__actions .btn-primary").click
      expect(page).to have_css(".topic-post")
    end

    expect(Topic.last.title).to eq("Frost on the reeds")
    expect(Topic.last.first_post.raw).to include("#{words}\n\nAnd the sky?")
  end

  it "posts a help request, and has the rich editor back after a reload" do
    save_draft("help", { description: words })
    visit "/about"
    lose_scripts do
      open_form("help")
      expect(page).to have_css(note, count: 1)
      expect(find(plain_box).value).to eq(words)
    end

    visit "/submit?type=help"
    find(".npn-image-form__draft-load").click
    expect(page).to have_css(".npn-field__editor .ProseMirror em", text: "too bright")
    expect(page).to have_no_css(note)
    expect(member.user_option.reload.composition_mode).to eq(
      UserOption.composition_mode_types[:rich],
    )
  end
end
