import { click, fillIn, settled, visit, waitUntil } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { i18n } from "discourse-i18n";

// After Save, Setup says so under the button and leads someone who hasn't
// introduced themselves yet on to the introduction form.

const SAVE = ".npn-image-form__actions .btn";
const STATUS = ".npn-setup-form [role='status']";
const NEXT = `${STATUS} a.btn`;

// `forum.answer` is what the forum does with the next Save: "accept",
// "refuse", or a promise to wait for first.
function setup(needs, { invite }) {
  const forum = { answer: "accept", saves: 0 };

  needs.hooks.beforeEach(() => {
    forum.answer = "accept";
    forum.saves = 0;
  });
  needs.user({ username: "eviltrout", id: 19 });
  needs.settings({ npn_submissions_enabled: true, location_enabled: false });
  needs.pretender((server, helper) => {
    server.get("/u/eviltrout.json", () =>
      helper.response({
        user: {
          id: 19,
          username: "eviltrout",
          can_edit: true,
          bio_raw: "Hello there",
          website: "https://eviltrout.com",
          avatar_template: "/letter_avatar/eviltrout/{size}/abc.png",
          user_option: {},
          custom_fields: {},
          npn_invite_introduction: invite,
        },
      })
    );
    server.put("/u/eviltrout.json", async () => {
      forum.saves++;
      if (forum.answer === "refuse") {
        return helper.response(422, { errors: ["That website isn't allowed"] });
      }
      await forum.answer;
      return helper.response({ user: {} });
    });
  });

  return forum;
}

acceptance("NPN Submissions | Setup | not introduced yet", function (needs) {
  const forum = setup(needs, { invite: true });

  test("offers the introduction form after Save, not before", async function (assert) {
    await visit("/setup");
    assert.dom(STATUS).exists("the region is there for a screen reader");
    assert.dom(STATUS).hasText("");

    await click(SAVE);

    assert.dom(STATUS).includesText(i18n("npn_submissions.setup.saved"));
    assert
      .dom(NEXT)
      .hasText(i18n("npn_submissions.setup.next_introduction"))
      .hasAttribute("href", "/submit?type=introduction");
  });

  test("takes the message away when something is changed again", async function (assert) {
    await visit("/setup");
    await click(SAVE);
    await fillIn("#npn-setup-website", "https://example.com");

    assert.dom(STATUS).hasText("");

    await click(SAVE);
    assert.dom(NEXT).exists();
  });

  test("doesn't call words saved that were typed during Save", async function (assert) {
    let arrive;
    forum.answer = new Promise((resolve) => (arrive = resolve));

    await visit("/setup");
    click(SAVE);
    await waitUntil(() => forum.saves === 1);
    fillIn("#npn-setup-website", "https://example.com");
    await waitUntil(
      () =>
        document.querySelector("#npn-setup-website").value ===
        "https://example.com"
    );
    arrive();
    await settled();

    assert.dom(STATUS).hasText("");
    assert.dom(SAVE).isEnabled().hasClass("btn-primary");
  });

  test("doesn't say that it's saved when Save is refused", async function (assert) {
    await visit("/setup");
    await click(SAVE);
    assert.dom(NEXT).exists();

    forum.answer = "refuse";
    await click(SAVE);

    assert.dom(".dialog-body").includesText("That website isn't allowed");
    assert.dom(STATUS).hasText("");
  });
});

acceptance("NPN Submissions | Setup | introduced already", function (needs) {
  setup(needs, { invite: false });

  test("says that the profile is saved, and no more", async function (assert) {
    await visit("/setup");
    await click(SAVE);

    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
    assert.dom(NEXT).doesNotExist();
  });
});
