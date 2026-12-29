import {
  click,
  currentURL,
  fillIn,
  findAll,
  settled,
  triggerEvent,
  visit,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import sinon from "sinon";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import {
  acceptance,
  updateCurrentUser,
} from "discourse/tests/helpers/qunit-helpers";
import NpnWritingBox from "discourse/plugins/discourse-npn-submissions/discourse/services/npn-writing-box";
import DraftServer from "../helpers/draft-server";
import { FORMS } from "../helpers/ready-drafts";

const BOX = ".npn-field__editor textarea.d-editor-input";
const NOTE = ".npn-field__plain-editor-note";
const PICK_DRAFT = ".npn-image-form__draft-load";
const SUBMIT = ".npn-image-form__actions .btn-primary";
const FILE_INPUT = ".npn-upload-zone input[type='file']";

const wordsIn = (boxes) => boxes.map((box) => box.value).filter(Boolean);

// The code of Discourse's rich editor is a file of its own. When it's lost, the
// forms fall back on Discourse's plain box.
acceptance("NPN Submissions | Submit form | no rich editor", function (needs) {
  const server = new DraftServer();
  const posts = [];
  let editorFile;

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_max_single_images: 5,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((pretender, helper) => {
    server.serve(pretender, helper);
    pretender.post("/npn-submissions/submissions", ({ requestBody }) => {
      posts.push(JSON.parse(requestBody));
      return helper.response({ submission: { topic_url: "/t/280" } });
    });
  });

  needs.hooks.beforeEach(() => {
    server.reset();
    posts.length = 0;
    editorFile = Promise.withResolvers();
    // Nobody may be waiting for it, and QUnit stops at an unhandled rejection.
    editorFile.promise.catch(() => {});
    updateCurrentUser({
      user_option: { composition_mode: USER_OPTION_COMPOSITION_MODES.rich },
    });
    sinon
      .stub(NpnWritingBox.prototype, "loadRichEditor")
      .callsFake(() => editorFile.promise);
  });

  async function loseEditor() {
    editorFile.reject(new TypeError("Importing a module script failed."));
    await settled();
  }

  for (const [name, draft] of Object.entries(FORMS)) {
    test(`${name}: a draft can be finished and submitted`, async function (assert) {
      server.add({ title: "Frost on the reeds", ...draft });
      await visit(`/submit?type=${name}`);
      await click(PICK_DRAFT);
      assert.dom(BOX).doesNotExist("the form waits for the editor");

      await loseEditor();
      assert.dom(BOX).exists();
      assert.dom(NOTE).exists({ count: 1 });
      const words = Object.values(draft.data?.fields ?? {});
      for (const written of wordsIn(findAll(BOX))) {
        assert.true(words.includes(written), `“${written}” is as it was saved`);
      }

      await fillIn(findAll(BOX)[0], "The reeds *glow*.");
      await click(SUBMIT);
      assert.true(currentURL().startsWith("/t/"));
      assert.true(
        Object.values(posts[0].data.fields).includes("The reeds *glow*.")
      );
    });
  }

  test("setup: the bio can be written", async function (assert) {
    await visit("/setup");
    assert.dom(BOX).doesNotExist();
    await loseEditor();
    assert.dom(NOTE).exists({ count: 1 });
    await fillIn(BOX, "I photograph frost.");
    assert.dom(BOX).hasValue("I photograph frost.");
  });

  test("the form goes on saving while it waits", async function (assert) {
    await visit("/submit?type=image&form=new");
    await fillIn("#npn-title", "Frost on the reeds");
    await triggerEvent(FILE_INPUT, "change", {
      files: [new File(["frost"], "frost.png", { type: "image/png" })],
    });
    const saved = () => server.drafts[0];
    await waitUntil(() => saved()?.images?.length === 1, { timeout: 5000 });
    assert.strictEqual(saved().title, "Frost on the reeds");
    assert.dom(BOX).doesNotExist("the form still waits for the editor");

    await loseEditor();
    await fillIn(findAll(BOX)[0], "Is the frost too bright?");
    await waitUntil(
      () =>
        saved().data.fields?.feedback_requested === "Is the frost too bright?",
      { timeout: 5000 }
    );
    assert.strictEqual(saved().images.length, 1, "with its photograph");
    assert.strictEqual(server.drafts.length, 1);
  });
});
