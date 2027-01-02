import {
  click,
  fillIn,
  triggerEvent,
  visit,
  waitFor,
} from "@ember/test-helpers";
import { test } from "qunit";
import { REVEAL_EVENT } from "discourse/lib/highlight-html";
import { cloneJSON } from "discourse/lib/object";
import topicFixtures from "discourse/tests/fixtures/topic";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const PICTURE = "/images/d-logo-sketch.png";
const FINISHED = {
  id: 7,
  url: PICTURE,
  base62_sha1: "finished",
  width: 690,
  height: 460,
};
const RAW = { ...FINISHED, id: 8, base62_sha1: "raw" };
const RAW_FILE = {
  raw: RAW,
  finished: FINISHED,
  note: "I darkened <b>the sky</b>.",
  compare: null,
  first_impressions: false,
};
const EDITOR = {
  submission_id: 3,
  finished: FINISHED,
  first_impressions: false,
};
const COOKED = `<p>A revised version</p><p><img src="${PICTURE}" data-base62-sha1="finished" width="69" height="46"></p><p id="words">Does it work?</p>`;
const TOPIC = "/t/internationalization-localization/280";

acceptance("NPN Submissions | Raw file", function (needs) {
  let fields, cooked, saved;

  needs.user();
  needs.settings({ npn_submissions_enabled: true });
  needs.hooks.beforeEach(() => {
    fields = {};
    cooked = COOKED;
    saved = [];
  });
  needs.pretender((server, helper) => {
    const answer = () => {
      const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
      topic.post_stream.posts[0].cooked = cooked;
      return helper.response({ ...topic, ...fields });
    };
    server.get("/t/280.json", answer);
    server.get("/t/280/:post.json", answer);
    server.put("/npn-submissions/submissions/3/raw-file", (request) => {
      const body = JSON.parse(request.requestBody);
      saved.push(body);
      return helper.response({
        raw_file: { ...RAW_FILE, note: body.note, compare: body.compare },
      });
    });
    server.delete("/npn-submissions/submissions/3/raw-file", () => {
      saved.push("removed");
      return [204, {}, ""];
    });
  });

  test("opens large from a button under the photograph", async function (assert) {
    fields = { npn_raw_file: RAW_FILE };
    await visit(TOPIC);

    assert
      .dom("#post_1 .npn-raw-file + #words")
      .exists("the button is between the photograph and the words");
    assert.dom(".npn-raw-file__edit").doesNotExist();
    assert.dom(".npn-raw-file").exists({ count: 1 });

    await click(".npn-raw-file__see");
    assert.dom(".npn-raw-viewer__slider").exists("the shapes match");
    assert
      .dom(".npn-raw-viewer__note p")
      .hasText("I darkened <b>the sky</b>.", "the note is plain text");

    await fillIn(".npn-raw-viewer__range", 80);
    assert
      .dom(".npn-raw-viewer__slider")
      .hasAttribute("style", /--position:\s*80%/);

    await click(".npn-raw-viewer__mode:last-child");
    assert.dom(".npn-raw-viewer__figure").exists({ count: 2 });
    assert.dom(".npn-raw-viewer__slider").doesNotExist();
  });

  test("waits in the hidden notes of a first-impressions post", async function (assert) {
    fields = { npn_raw_file: { ...RAW_FILE, first_impressions: true } };
    cooked = `${COOKED}<div class="spoiler"><p>My notes</p></div>`;
    await visit(TOPIC);

    // The spoiler plugin renames the class when it is there.
    const mount = document.querySelector("#post_1 .npn-raw-file");
    const notes = mount.parentElement;
    assert.dom(notes).includesText("My notes");
    assert.dom(".npn-raw-file__first").doesNotExist();

    let reveals = 0;
    notes.addEventListener(REVEAL_EVENT, () => reveals++);
    notes.classList.add("spoiler-blurred");
    await click(".npn-raw-file__see");
    assert.dom(".npn-raw-viewer").doesNotExist("the notes come first");
    assert.strictEqual(reveals, 1, "the press shows the notes");

    notes.classList.remove("spoiler-blurred");
    await click(".npn-raw-file__see");
    assert.dom(".npn-raw-viewer").exists();
  });

  test("asks for first impressions when there are no hidden notes", async function (assert) {
    fields = { npn_raw_file: { ...RAW_FILE, first_impressions: true } };
    await visit(TOPIC);
    assert.dom("#post_1 .npn-raw-file:last-child").exists();
    assert.dom(".npn-raw-file__first").exists();
  });

  test("the photographer changes and removes it", async function (assert) {
    fields = { npn_raw_file: RAW_FILE, npn_raw_file_editor: EDITOR };
    await visit(TOPIC);

    await click(".npn-raw-file__edit");
    await fillIn("#npn-raw-file-note", "Warmer light");
    await click(".npn-raw-field__mode:last-child");
    await click(".npn-raw-file-modal .btn-primary");
    assert.deepEqual(saved, [
      { upload_id: 8, note: "Warmer light", compare: "side_by_side" },
    ]);
    assert.dom(".npn-raw-file-modal").doesNotExist();

    await click(".npn-raw-file__see");
    assert.dom(".npn-raw-viewer__note p").hasText("Warmer light");
    assert.dom(".npn-raw-viewer__figure").exists({ count: 2 });
    await click(".npn-raw-viewer .modal-close");

    await click(".npn-raw-file__edit");
    await click(".npn-raw-file-modal__remove");
    assert.strictEqual(saved.at(-1), "removed");
    assert.dom(".npn-raw-file__see").doesNotExist();
    assert.dom(".npn-raw-file__edit").hasText("Add the raw file");
  });

  test("says nothing in a topic without one", async function (assert) {
    await visit(TOPIC);
    assert.dom(".npn-raw-file").doesNotExist();
  });
});

for (const form of ["new", "classic"]) {
  acceptance(`NPN Submissions | Raw file | ${form} form`, function (needs) {
    let uploadId, drafts, saves;

    needs.user({ can_npn_submit: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_new_image_form_enabled: true,
      npn_submissions_ai_tag_suggestions_enabled: false,
    });
    needs.hooks.beforeEach(() => {
      uploadId = 8;
      saves = [];
      drafts = [
        {
          id: 1,
          title: "Reeds in the fog",
          submission_type: "image",
          critique_style: "standard",
          images: [{ ...FINISHED, original_filename: "reeds.png" }],
          data: { feedback_focus: "both", tags: ["reeds"], fields: {} },
        },
      ];
    });
    needs.pretender((server, helper) => {
      const save = ({ requestBody }) => {
        saves.push(JSON.parse(requestBody).data);
        return helper.response({ submission: { id: 1 } });
      };
      server.get("/npn-submissions/drafts", () => helper.response({ drafts }));
      server.post("/npn-submissions/drafts", save);
      server.put("/npn-submissions/drafts/:id", save);
      server.get("/npn-submissions/daily-limit", () =>
        helper.response({ limit_reached: false })
      );
      server.get("/npn-submissions/weekly-challenge", () =>
        helper.response({ challenge: null, between_challenges: false })
      );
      server.get("/npn-submissions/descriptive-tags", () =>
        helper.response({ constrained: false, tags: [] })
      );
      server.post("/uploads.json", () =>
        helper.response({ ...RAW, id: uploadId, filesize: 1000 })
      );
    });

    async function addRaw() {
      await visit(`/submit?type=image&form=${form}`);
      await click(".npn-image-form__draft-load");
      await click(".npn-raw-field__add");
      await triggerEvent(".npn-raw-field__zone input", "change", {
        files: [new File(["x"], "raw.png", { type: "image/png" })],
      });
      await waitFor(".npn-raw-field__thumb");
    }

    test("keeps the raw file and the note in the draft", async function (assert) {
      await addRaw();
      assert
        .dom(".npn-raw-field__mode.is-selected")
        .hasText("Slider", "the shapes match");

      await fillIn("#npn-raw-file-note", "Warmer light");
      await click(
        [...document.querySelectorAll(".npn-image-form__actions .btn")].find(
          (button) => button.textContent.includes("Save")
        )
      );
      const data = saves.at(-1);
      assert.strictEqual(data.raw_file_upload_id, 8);
      assert.strictEqual(data.raw_file_note, "Warmer light");
      assert.strictEqual(data.raw_file_compare, null);
      assert.strictEqual(data.images.length, 1, "it isn't a second photograph");
    });

    test("says so when it is the finished photograph", async function (assert) {
      uploadId = FINISHED.id;
      await addRaw();
      assert.dom(".npn-raw-field .npn-field__error").exists();
      await click(".npn-image-form__actions .btn-primary");
      assert.dom(".npn-image-form__validation").includesText("Raw file");
    });
  });
}
