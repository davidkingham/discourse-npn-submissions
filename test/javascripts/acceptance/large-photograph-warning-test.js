import {
  click,
  triggerEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const MB = 1024 * 1024;
const FILE_INPUT = ".npn-upload-zone input[type='file']";
const WARNING = ".npn-large-image-warning";
const ROW = ".npn-image-form__image-row";

// A real one-pixel PNG with padding after it, so it can be any size.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(size) {
  return new File([PIXEL, new Uint8Array(size - PIXEL.length)], "heron.png", {
    type: "image/png",
  });
}

// The colour profile check reads the file first, which the test helpers don't
// wait for, so wait for the photograph itself.
async function choose(size) {
  await triggerEvent(FILE_INPUT, "change", { files: [photo(size)] });
  await waitFor(ROW);
}

// Discourse shrinks a photograph over its size limit while it handles the
// upload and answers with the smaller size, so the form has to go by the
// member's own file. It once went by the answer, and the warning never showed.
acceptance("NPN Submissions | Large photograph warning", function (needs) {
  let holdUpload, finishUpload;

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
    npn_submissions_downsample_threshold_mb: 3,
    npn_submissions_export_guide_url: "/t/export-guide/1",
  });

  needs.pretender((server, helper) => {
    server.get("/npn-submissions/drafts", () =>
      helper.response({ drafts: [] })
    );
    server.post("/npn-submissions/drafts", () =>
      helper.response({ draft: { id: 1 } })
    );
    server.put("/npn-submissions/drafts/:id", () =>
      helper.response({ draft: { id: 1 } })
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
    server.post("/uploads.json", () => {
      const response = helper.response({
        id: 42,
        url: "/images/discourse-logo-sketch-small.png",
        original_filename: "heron.png",
        filesize: 0.2 * MB,
        width: 1400,
        height: 935,
      });
      return holdUpload
        ? new Promise((resolve) => {
            finishUpload = () => resolve(response);
          })
        : response;
    });
  });

  needs.hooks.beforeEach(() => {
    holdUpload = false;
    finishUpload = null;
  });

  for (const [form, url] of [
    ["the photo form", "/submit?type=image&form=new"],
    ["the classic image form", "/submit?type=image&form=classic"],
    ["the Weekly Challenge", "/submit?type=weekly_challenge"],
    ["the New Members Area", "/submit?type=new_member_image"],
    ["an introduction", "/submit?type=introduction"],
  ]) {
    test(`${form} warns about a photograph over the limit`, async function (assert) {
      await visit(url);
      await choose(3 * MB + 1);

      assert.dom(ROW).exists("the upload went ahead");
      assert.dom(WARNING).exists({ count: 1 });
      assert.dom(WARNING).includesText("over 3 MB").includesText("2000px");
      assert
        .dom(`${WARNING} a`)
        .hasAttribute("href", "/t/export-guide/1", "it links the guide");
    });
  }

  test("a project warns beside each large image", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:first-child");
    await choose(3 * MB + 1);

    assert.dom(`${ROW} ${WARNING}`).exists({ count: 1 });
  });

  test("the warning shows while the photograph is still uploading", async function (assert) {
    holdUpload = true;
    await visit("/submit?type=image&form=new");

    // Not awaited: the upload is held open, so the page wouldn't settle.
    const changed = triggerEvent(FILE_INPUT, "change", {
      files: [photo(3 * MB + 1)],
    });
    try {
      await waitUntil(() => finishUpload);
      assert.dom(".npn-upload-zone").hasClass("is-busy");
      assert.dom(WARNING).exists({ count: 1 });
    } finally {
      finishUpload?.();
      await changed;
    }
    await waitFor(ROW);
    assert.dom(`${ROW} ${WARNING}`).exists("it stays beside the photograph");
    assert.dom(WARNING).exists({ count: 1 });
  });

  test("a photograph at the limit gets no warning", async function (assert) {
    await visit("/submit?type=image&form=new");
    await choose(3 * MB);

    assert.dom(ROW).exists();
    assert.dom(WARNING).doesNotExist();
  });

  test("removing the photograph removes the warning", async function (assert) {
    await visit("/submit?type=image&form=new");
    await choose(3 * MB + 1);
    await click(".npn-image-form__remove");

    assert.dom(WARNING).doesNotExist();
  });
});
