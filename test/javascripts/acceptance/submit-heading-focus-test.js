import { visit, waitUntil } from "@ember/test-helpers";
import { test } from "qunit";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { i18n } from "discourse-i18n";
import DraftServer from "../helpers/draft-server.js";

const HEADING = ".npn-submissions h2";
const TITLES = {
  "image&form=new": "form.intro.image.title",
  "image&form=classic": "form.intro.image.title",
  weekly_challenge: "form.intro.weekly_challenge.title",
  project: "form.project.intro.title",
  introduction: "introduction.intro.title",
  new_member_image: "new_member_image.intro.title",
  help: "help.intro.title",
};

function setUp(needs, answers) {
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
  });
  needs.pretender((server, helper) => {
    new DraftServer().serve(server, helper);
    answers?.(server, helper);
  });
}

// Within the forum the browser loads no new page. A member who has it read aloud
// hears of a form only when the keyboard goes there and the page has a name.
acceptance("NPN Submissions | Submit | a form opens", function (needs) {
  needs.user({ can_npn_submit: true });
  setUp(needs);

  test("the keyboard goes to its heading, and the page has its name", async function (assert) {
    await visit("/latest");
    for (const [type, key] of Object.entries(TITLES)) {
      await visit(`/submit?type=${type}`);
      const title = i18n(`npn_submissions.${key}`);
      assert.dom(HEADING).hasText(title, type).isFocused(type);
      assert.true(document.title.startsWith(title), document.title);
    }
  });

  test("a member who went on with a reply meanwhile stays there", async function (assert) {
    let answer;
    pretender.get(
      "/npn-submissions/submissions/1/edit",
      () =>
        new Promise((resolve) => {
          answer = () => resolve(response(403, { errors: ["It is too old."] }));
        })
    );
    const openEdit = async (meanwhile) => {
      await visit("/latest");
      const opened = visit("/submit?edit=1");
      await waitUntil(() => answer);
      await meanwhile?.();
      answer();
      answer = null;
      await opened;
      assert.dom(".npn-submissions .alert").includesText("It is too old.");
    };

    await openEdit();
    assert.dom(".npn-submissions .alert").isFocused("a member hears why");

    const reply = document.createElement("textarea");
    document.querySelector("#reply-control").append(reply);
    await openEdit(() => reply.focus());
    assert.dom(reply).isFocused();
    reply.remove();
  });

  test("the choice of forms is read out too", async function (assert) {
    await visit("/latest");
    await visit("/submit");
    assert.dom(".npn-chooser__heading").isFocused();
  });

  test("a page that the browser loads is read from the top", async function (assert) {
    await visit("/submit?type=project");
    assert.dom(HEADING).exists().isNotFocused();
    assert.true(
      document.title.startsWith(i18n(`npn_submissions.${TITLES.project}`))
    );
  });
});

acceptance("NPN Submissions | Submit | another form opens", function (needs) {
  needs.user({ can_npn_submit: true });
  setUp(needs, (server, helper) =>
    server.get("/npn-submissions/weekly-challenge", () =>
      helper.response({ challenge: null, between_challenges: true })
    )
  );

  test("a member hears that there is no challenge this week", async function (assert) {
    await visit("/latest");
    await visit("/submit?type=weekly_challenge");
    const title = i18n("npn_submissions.form.intro.image.title");
    assert.dom(HEADING).hasText(title).isFocused();
    assert.strictEqual(
      this.owner.lookup("service:a11y").announcementHistory.at(-1)?.text,
      title
    );
  });
});

acceptance("NPN Submissions | Submit | not allowed", function (needs) {
  needs.user({ can_npn_submit: false });
  setUp(needs);

  test("a member hears why", async function (assert) {
    await visit("/latest");
    await visit("/submit?type=image");
    assert.dom(".npn-submissions .alert").isFocused();
  });
});

acceptance("NPN Submissions | Submit | no form opens", function (needs) {
  setUp(needs);

  test("a visitor hears why", async function (assert) {
    await visit("/latest");
    await visit("/submit?type=image");
    assert.dom(".npn-guest-notice__title").isFocused();
    assert.false(
      document.title.includes(
        i18n(`npn_submissions.${TITLES["image&form=new"]}`)
      )
    );
  });
});
