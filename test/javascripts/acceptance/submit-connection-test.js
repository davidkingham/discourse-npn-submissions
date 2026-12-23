import { click, currentURL, fillIn, visit, waitFor } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const DIALOG = ".dialog-body";
const CLOSE_DIALOG = ".dialog-footer .btn-primary";
const PRIMARY = ".npn-image-form__actions .btn-primary";
const HELP = {
  id: 1,
  submission_type: "help",
  title: "Frost on the reeds",
  data: { fields: { description: "The page is frozen." } },
};

// Core's ajax() never settles when a request can't get out, unless it is told
// to, and whatever waits for it waits for good.
acceptance("NPN Submissions | Submit form | no connection", function (needs) {
  const connection = {};
  let drafts;

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((server, helper) => {
    const answer = (body) => (request) => {
      if (!connection.online) {
        // What the browser does when the connection drops.
        setTimeout(() => request.onerror(new Event("error")));
        return new Promise(() => {});
      }
      return helper.response(body(request));
    };
    const store = answer((request) => {
      drafts = [{ id: 1, ...JSON.parse(request.requestBody) }];
      return { submission: drafts[0] };
    });
    server.get(
      "/npn-submissions/drafts",
      answer(() => ({ drafts }))
    );
    server.post("/npn-submissions/drafts", store);
    server.put("/npn-submissions/drafts/:id", store);
    server.post(
      "/npn-submissions/preview",
      answer(() => ({ cooked: "<p>The page is frozen.</p>", tags: [] }))
    );
    server.get(
      "/npn-submissions/submissions/:id/edit",
      answer(() => ({ submission: HELP }))
    );
    server.put(
      "/npn-submissions/submissions/:id",
      answer(() => ({ submission: { topic_url: "/t/280" } }))
    );
    server.get("/npn-submissions/daily-limit", () =>
      helper.response({ limit_reached: false })
    );
    server.get("/npn-submissions/weekly-challenge", () =>
      helper.response({ challenge: null, between_challenges: false })
    );
    server.get("/npn-submissions/descriptive-tags", () =>
      helper.response({ constrained: false, tags: [] })
    );
  });

  needs.hooks.beforeEach(() => {
    connection.online = true;
    drafts = [];
  });

  for (const [from, to] of [
    ["new", "classic"],
    ["classic", "new"],
  ]) {
    test(`the ${from} image form stays open until its words are saved`, async function (assert) {
      const link = `.npn-image-form a[href*='form=${to}']`;
      await visit(`/submit?type=image&form=${from}`);
      connection.online = false;
      await fillIn("#npn-title", "Frost on the reeds");
      await click(link);
      await waitFor(DIALOG);
      await click(CLOSE_DIALOG);

      assert.strictEqual(currentURL(), `/submit?type=image&form=${from}`);
      assert.dom("#npn-title").hasValue("Frost on the reeds");

      connection.online = true;
      await click(link);
      assert.true(currentURL().includes(`form=${to}`));
      assert.dom("#npn-title").hasValue("Frost on the reeds");
    });
  }

  test("a picked draft can be picked again", async function (assert) {
    drafts = [HELP];
    await visit("/submit?type=help");
    connection.online = false;
    await click(".npn-image-form__draft-load");
    await waitFor(DIALOG);
    await click(CLOSE_DIALOG);
    assert.dom(".npn-image-form__drafts").hasAttribute("open");

    connection.online = true;
    await click(".npn-image-form__draft-load");
    assert.dom("#npn-title").hasValue("Frost on the reeds");
  });

  test("a preview doesn't leave the form waiting", async function (assert) {
    drafts = [HELP];
    await visit("/submit?type=help");
    await click(".npn-image-form__draft-load");
    connection.online = false;
    await click(".npn-image-form__actions .btn-default:nth-child(2)");
    await waitFor(DIALOG);
    await click(CLOSE_DIALOG);
    assert.dom(PRIMARY).isEnabled();
  });

  test("opening a published post says what went wrong", async function (assert) {
    connection.online = false;
    await visit("/submit?edit=1");
    assert
      .dom(".npn-submissions .alert-error")
      .includesText("Sorry, an error has occurred.");
  });

  test("a published post can be saved again", async function (assert) {
    await visit("/submit?edit=1");
    await fillIn("#npn-title", "Frost on the reeds at dawn");
    connection.online = false;
    await click(PRIMARY);
    await waitFor(DIALOG);
    await click(CLOSE_DIALOG);

    assert.dom("#npn-title").hasValue("Frost on the reeds at dawn");
    assert.dom(PRIMARY).isEnabled();

    connection.online = true;
    await click(PRIMARY);
    assert.true(currentURL().startsWith("/t/"));
  });
});
