import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const LINE = "A critique community. 14 days free, then $49 a year.";
const URL = "https://www.example.com/pricing/?from=forum-topic";
const SETTINGS = {
  npn_submissions_enabled: true,
  npn_submissions_guest_line: LINE,
  npn_submissions_guest_line_url: URL,
};

acceptance("NPN Submissions | Guest line | signed out", function (needs) {
  needs.settings(SETTINGS);

  test("shows once, under the first post", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom(".npn-guest-line").exists({ count: 1 });
    assert.dom("[data-post-number='1'] .npn-guest-line").includesText(LINE);
    assert.dom(".npn-guest-line a").exists({ count: 1 });
    assert.dom(".npn-guest-line a").hasAttribute("href", URL);
  });

  test("follows the reader to the next topic", async function (assert) {
    await visit("/t/internationalization-localization/280");
    await visit("/t/1-3-0beta9-no-rate-limit-popups/28830");

    assert.dom(".npn-guest-line").exists({ count: 1 });
  });

  test("stays off private messages", async function (assert) {
    await visit("/t/34");

    assert.dom("[data-post-number='1']").exists();
    assert.dom(".npn-guest-line").doesNotExist();
  });
});

acceptance("NPN Submissions | Guest line | signed in", function (needs) {
  needs.user();
  needs.settings(SETTINGS);

  test("shows nothing", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom("[data-post-number='1']").exists();
    assert.dom(".npn-guest-line").doesNotExist();
  });
});

acceptance("NPN Submissions | Guest line | no words set", function (needs) {
  needs.settings({ ...SETTINGS, npn_submissions_guest_line: "" });

  test("shows nothing", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom("[data-post-number='1']").exists();
    assert.dom(".npn-guest-line").doesNotExist();
  });
});

acceptance("NPN Submissions | Guest line | no address set", function (needs) {
  needs.settings({ ...SETTINGS, npn_submissions_guest_line_url: "" });

  test("shows the words without a link", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom(".npn-guest-line").includesText(LINE);
    assert.dom(".npn-guest-line a").doesNotExist();
  });
});
