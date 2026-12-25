import {
  click,
  currentURL,
  fillIn,
  triggerEvent,
  visit,
  waitFor,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const PICK_DRAFT = ".npn-image-form__draft-load";
const SUBMIT = ".npn-image-form__actions .btn-primary";
const NOTE = ".npn-kept-both";

const help = (id, description, updated_at) => ({
  id,
  submission_type: "help",
  title: "Frost on the reeds",
  updated_at,
  data: { fields: { description } },
});

acceptance("NPN Submissions | Submit form | two devices", function (needs) {
  let drafts, submitted, otherGone;

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((server, helper) => {
    server.get("/npn-submissions/drafts", () =>
      helper.response({
        drafts: drafts.filter(({ id }) => !(otherGone && id === 1)),
      })
    );
    // Draft 1 has been changed on another device since the form opened it.
    server.put("/npn-submissions/drafts/:id", (request) => {
      const kept_both = request.params.id === "1";
      if (kept_both) {
        drafts = [
          {
            ...drafts[0],
            ...help(2, "Mine", "2026-12-23T18:30:00.000Z"),
            submission_type: drafts[0].submission_type,
          },
          ...drafts,
        ];
      }
      return helper.response({ submission: drafts[0], kept_both });
    });
    server.get("/npn-submissions/daily-limit", () =>
      helper.response({ limit_reached: false })
    );
    server.get("/npn-submissions/weekly-challenge", () =>
      helper.response({ challenge: null, between_challenges: false })
    );
    server.get("/npn-submissions/descriptive-tags", () =>
      helper.response({ constrained: false, tags: [] })
    );
    server.post("/npn-submissions/submissions", (request) => {
      submitted.push(JSON.parse(request.requestBody));
      return helper.response({ submission: { topic_url: "/t/280" } });
    });
  });

  needs.hooks.beforeEach(() => {
    drafts = [help(1, "Theirs", "2026-12-23T18:00:00.000Z")];
    submitted = [];
    otherGone = false;
  });

  test("says that both versions are kept, and offers the other", async function (assert) {
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    assert.dom(PICK_DRAFT).doesNotExist();
    assert.dom(NOTE).doesNotExist();

    await fillIn("#npn-title", "Frost on the reeds at dawn");
    assert.dom(NOTE).includesText("Both versions are kept.");
    assert.dom(PICK_DRAFT).exists({ count: 1 });
    assert.dom("#npn-title").hasValue("Frost on the reeds at dawn");
  });

  test("says so too when the member picks another draft", async function (assert) {
    drafts.push({
      ...help(3, "Fog", "2026-12-23T17:00:00.000Z"),
      title: "Fog",
    });
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    fillIn("#npn-title", "Frost on the reeds at dawn");
    await click(PICK_DRAFT);
    await waitFor(".dialog-body");
    assert.dom(".dialog-body").includesText("Both versions are kept.");
    await click(".dialog-footer .btn-primary");
    assert.dom("#npn-title").hasValue("Fog");
    assert.dom(NOTE).doesNotExist();
    assert.dom(PICK_DRAFT).exists({ count: 2 });
  });

  test("says it together with what the other draft has lost", async function (assert) {
    drafts.push({
      ...help(3, "Fog", "2026-12-23T17:00:00.000Z"),
      missing_files: { count: 1, notes: [] },
    });
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    fillIn("#npn-title", "Frost on the reeds at dawn");
    await click(PICK_DRAFT);
    await waitFor(".dialog-body");
    assert.dom(".dialog-body").includesText("Both versions are kept.");
    assert.dom(".dialog-body").includesText("A file in this draft");
  });

  test("asks for a second press before it posts one of the two", async function (assert) {
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    await click(SUBMIT);
    await waitFor(".dialog-body");
    assert.dom(".dialog-body").includesText("it hasn’t been posted yet");
    assert.deepEqual(submitted, []);
    await click(".dialog-footer .btn-primary");

    await click(SUBMIT);
    assert.true(currentURL().startsWith("/t/"));
    assert.strictEqual(submitted.length, 1);
    assert.strictEqual(submitted[0].draft_id, 2);
    assert.true(submitted[0].form_key.length > 20);
    assert.strictEqual(submitted[0].user_id, 19);
  });

  test("asks too when the note was already there", async function (assert) {
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    await fillIn("#npn-title", "Frost on the reeds at dawn");
    assert.dom(NOTE).exists();
    await click(SUBMIT);
    await waitFor(".dialog-body");
    assert.dom(".dialog-body").includesText("it hasn’t been posted yet");
    assert.deepEqual(submitted, []);
    await click(".dialog-footer .btn-primary");

    await click(SUBMIT);
    assert.true(currentURL().startsWith("/t/"));
    assert.strictEqual(submitted.length, 1);
  });

  test("says so when the other one was posted or discarded since", async function (assert) {
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    await fillIn("#npn-title", "Frost on the reeds at dawn");
    assert.dom(PICK_DRAFT).exists({ count: 1 });
    otherGone = true;
    await click(SUBMIT);
    await waitFor(".dialog-body");
    assert.dom(".dialog-body").includesText("already posted or discarded");
    assert.deepEqual(submitted, []);
    await click(".dialog-footer .btn-primary");
    assert.dom(PICK_DRAFT).doesNotExist("the list no longer offers it");
    assert.dom(NOTE).doesNotExist();

    await click(SUBMIT);
    assert.true(currentURL().startsWith("/t/"));
    assert.strictEqual(submitted.length, 1);
  });

  test("still has the note in the other photo form", async function (assert) {
    drafts[0].submission_type = "image";
    await visit("/submit?type=image&form=new&draft=1");
    await fillIn("#npn-title", "Frost on the reeds at dawn");
    assert.dom(NOTE).exists();
    await click(".npn-image-form a[href*='form=classic']");
    assert.true(currentURL().includes("draft=2"));
    assert.dom(NOTE).exists();
  });

  test("posts once when Enter is pressed twice", async function (assert) {
    drafts = [help(2, "Mine", "2026-12-23T18:30:00.000Z")];
    await visit("/submit?type=help");
    await click(PICK_DRAFT);
    triggerEvent(".npn-help-form", "submit");
    await triggerEvent(".npn-help-form", "submit");
    assert.true(currentURL().startsWith("/t/"));
    assert.strictEqual(submitted.length, 1);
    assert.dom(".dialog-body").doesNotExist();
  });

  test("tells two drafts of one name apart by their time", async function (assert) {
    drafts.unshift(help(2, "Mine", "2026-12-23T18:30:00.000Z"), {
      ...help(3, "Other", "2026-12-23T18:30:00.000Z"),
      title: "Fog",
    });
    await visit("/submit?type=help");
    const names = [...document.querySelectorAll(PICK_DRAFT)].map((e) =>
      e.innerText.trim()
    );
    assert.strictEqual(new Set(names).size, 3);
    assert.true(/^Frost on the reeds \(Dec 2\d, 2026 .+\)$/.test(names[0]));
    assert.strictEqual(names[1], "Fog");
  });
});
