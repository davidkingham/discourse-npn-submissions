# frozen_string_literal: true

describe "NPN submissions | the line for signed-out readers" do
  fab!(:topic) { Fabricate(:post).topic }

  before { SiteSetting.npn_submissions_enabled = true }

  it "isn't printed" do
    visit topic.relative_url
    expect(page).to have_css(".npn-guest-line")

    page.driver.with_browser_page do |browser_page|
      session = browser_page.context.new_cdp_session(browser_page)
      session.send_message("Emulation.setEmulatedMedia", params: { media: "print" })
      expect(page).to have_no_css(".npn-guest-line")
    ensure
      session&.detach
    end
  end

  it "breaks a very long word", mobile: true do
    SiteSetting.npn_submissions_guest_line = "https://example.com/#{"reeds" * 60}"
    visit topic.relative_url
    expect(page).to have_css(".npn-guest-line")

    line = page.evaluate_script(<<~JS)
      (({ scrollWidth, clientWidth }) => [scrollWidth, clientWidth])(document.querySelector(".npn-guest-line"))
    JS
    expect(line.first).to eq(line.last)
  end
end
