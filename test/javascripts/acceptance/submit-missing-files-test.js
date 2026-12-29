import { click, visit, waitFor } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import DraftServer from "../helpers/draft-server";
import { FORMS } from "../helpers/ready-drafts";

const PICK_DRAFT = ".npn-image-form__draft-load";
const MESSAGE = ".dialog-body";

acceptance("NPN Submissions | Submit form | missing files", function (needs) {
  const server = new DraftServer();

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });
  needs.pretender((pretender, helper) => server.serve(pretender, helper));
  needs.hooks.beforeEach(() => server.reset());

  for (const [form, draft] of Object.entries(FORMS)) {
    test(`${form}: says that a file of the draft is gone`, async function (assert) {
      server.add({ ...draft, missing_files: { count: 1, notes: [] } });
      await visit(`/submit?type=${form}`);
      await click(PICK_DRAFT);
      await waitFor(MESSAGE);
      assert.dom(MESSAGE).includesText("A file in this draft");
      assert.dom(MESSAGE).doesNotIncludeText("note");
    });
  }

  test("shows the notes of the files as they were written", async function (assert) {
    const notes = [
      `Fog & "frost" <b>at dawn</b>`,
      "<script>reeds</script> &amp; ice",
    ];
    server.add({ ...FORMS.project, missing_files: { count: 3, notes } });
    await visit("/submit?type=project");
    await click(PICK_DRAFT);
    await waitFor(MESSAGE);
    assert.dom(MESSAGE).includesText("3 files in this draft");
    notes.forEach((note) => assert.dom(MESSAGE).includesText(note));
    assert.dom(`${MESSAGE} b, ${MESSAGE} script`).doesNotExist();
    assert.dom(MESSAGE).doesNotIncludeText("<br>");
    assert.dom(`${MESSAGE} br`).exists({ count: 6 }, "each on its own line");
  });

  test("says nothing when all files are there", async function (assert) {
    server.add({ ...FORMS.introduction, missing_files: null });
    await visit("/submit?type=introduction");
    await click(PICK_DRAFT);
    assert.dom(PICK_DRAFT).doesNotExist();
    assert.dom(MESSAGE).doesNotExist();
  });
});
