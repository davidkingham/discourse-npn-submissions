import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { cloneJSON } from "discourse/lib/object";
import topicFixtures from "discourse/tests/fixtures/topic";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const LINE = "A critique community. 14 days free, then $49 a year.";
const TRIAL = "https://members.example.com/checkout";
const MORE = "https://www.example.com/how-critique-works/";
const HUB = "https://www.example.com/auth/sign-in/";
const SETTINGS = {
  npn_submissions_enabled: true,
  npn_submissions_topic_preview_enabled: true,
  npn_submissions_guest_line: LINE,
  npn_submissions_trial_url: TRIAL,
  npn_submissions_topic_preview_more_url: MORE,
  npn_submissions_member_hub_url: HUB,
};

function previewOf(preview) {
  return (server, helper) => {
    server.get("/t/280.json", () => {
      const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
      topic.npn_preview = preview;
      return helper.response(topic);
    });
  };
}

acceptance("NPN Submissions | Preview panel | signed out", function (needs) {
  needs.settings(SETTINGS);
  needs.pretender(previewOf({ reply_count: 6, first_reply_after: 7500 }));

  test("says how many critiques there are and how to read them", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom(".npn-preview-panel").exists({ count: 1 });
    assert
      .dom(".npn-preview-panel__heading")
      .hasText("6 critiques from NPN members");
    assert
      .dom(".npn-preview-panel__first-reply")
      .hasText("The first one came 2 hours after this was posted.");
    assert.dom(".npn-preview-panel__body").includesText(LINE);
    assert.dom(".npn-preview-panel__trial").hasAttribute("href", TRIAL);
    assert.dom(".npn-preview-panel__sign-in").exists();
    assert.dom(".npn-preview-panel__more").hasAttribute("href", MORE);
  });

  test("takes the place of the line for signed-out readers", async function (assert) {
    await visit("/t/internationalization-localization/280");

    assert.dom(".npn-guest-line").doesNotExist();
  });

  test("stays off a topic that isn't a preview", async function (assert) {
    await visit("/t/1-3-0beta9-no-rate-limit-popups/28830");

    assert.dom("[data-post-number='1']").exists();
    assert.dom(".npn-preview-panel").doesNotExist();
    assert.dom(".npn-guest-line").exists();
  });
});

acceptance(
  "NPN Submissions | Preview panel | no critiques yet",
  function (needs) {
    needs.settings(SETTINGS);
    needs.pretender(previewOf({ reply_count: 0, first_reply_after: null }));

    test("leaves the count and the wait out", async function (assert) {
      await visit("/t/internationalization-localization/280");

      assert
        .dom(".npn-preview-panel__heading")
        .hasText("Critiques are for members");
      assert.dom(".npn-preview-panel__first-reply").doesNotExist();
    });
  }
);

acceptance(
  "NPN Submissions | Preview panel | a slow first critique",
  function (needs) {
    needs.settings(SETTINGS);
    needs.pretender(previewOf({ reply_count: 1, first_reply_after: 400000 }));

    test("leaves the wait out", async function (assert) {
      await visit("/t/internationalization-localization/280");

      assert
        .dom(".npn-preview-panel__heading")
        .hasText("1 critique from an NPN member");
      assert.dom(".npn-preview-panel__first-reply").doesNotExist();
    });
  }
);

acceptance(
  "NPN Submissions | Preview panel | signed in without a membership",
  function (needs) {
    needs.user();
    needs.settings(SETTINGS);
    needs.pretender(previewOf({ reply_count: 6, first_reply_after: 1200 }));

    test("points to the Member Hub", async function (assert) {
      await visit("/t/internationalization-localization/280");

      assert
        .dom(".npn-preview-panel__first-reply")
        .hasText("The first one came within an hour of this being posted.");
      assert.dom(".npn-preview-panel__member-hub").hasAttribute("href", HUB);
      assert.dom(".npn-preview-panel__sign-in").doesNotExist();
      assert.dom(".npn-preview-panel__trial").doesNotExist();
      assert
        .dom(".npn-preview-panel__body")
        .hasText("Critiques are for members.");
    });
  }
);
