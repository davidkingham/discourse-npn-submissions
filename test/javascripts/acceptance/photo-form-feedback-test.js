import {
  click,
  fillIn,
  settled,
  triggerEvent,
  visit,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { FORMS as READY_DRAFTS } from "../helpers/ready-drafts";

// A real one-pixel PNG, so the browser can draw the thumbnail.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(name = "heron.png") {
  return new File([PIXEL], name, { type: "image/png" });
}

// The photo-first critique form, as Clarity saw members use it: clicks on the
// drop zone that showed nothing, and rage clicks on "Untitled" in the "What
// critics will see" card, where members expected to type a title.
acceptance("NPN Submissions | Photo form | click feedback", function (needs) {
  let finishUpload = null;
  let drafts = [];

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_new_image_form_default: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((server, helper) => {
    server.get("/npn-submissions/drafts", () => helper.response({ drafts }));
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
    // Held open until the test lets it finish, to see the form mid-upload.
    server.post("/uploads.json", () => {
      return new Promise((resolve) => {
        finishUpload = () =>
          resolve(
            helper.response({
              id: 42,
              url: "/images/discourse-logo-sketch-small.png",
              original_filename: "heron.png",
              filesize: 1000,
              width: 300,
              height: 200,
            })
          );
      });
    });
  });

  needs.hooks.beforeEach(() => {
    finishUpload = null;
    drafts = [];
  });

  test("the title in the preview card takes you to the title box", async function (assert) {
    await visit("/submit?type=image&form=new");

    assert
      .dom("button.npn-photo-form__summary-title")
      .exists("the preview card's title is a button, not plain text");
    assert
      .dom(".npn-photo-form__summary-title")
      .hasClass("is-untitled")
      .includesText("Untitled")
      .includesText("Add a title");

    await click(".npn-photo-form__summary-title");
    assert
      .dom("#npn-title")
      .isFocused("clicking it puts the cursor in the title box");

    await fillIn("#npn-title", "Frost on the reeds");
    assert
      .dom(".npn-photo-form__summary-title")
      .doesNotHaveClass("is-untitled")
      .includesText("Frost on the reeds")
      .includesText("Edit");
  });

  test("the tags in the preview card are words, not links", async function (assert) {
    drafts = [{ id: 3, title: "Reeds", ...READY_DRAFTS["image&form=new"] }];
    await visit("/submit?type=image&form=new");
    await click(".npn-image-form__draft-load");

    const card = ".npn-photo-form__summary-meta";
    assert.dom(`${card} .discourse-tag`).hasText("reeds");
    assert.dom(`${card} a`).doesNotExist("a press on it would do nothing");
  });

  test("choosing a photograph shows it on its way, then the photograph", async function (assert) {
    await visit("/submit?type=image&form=new");

    const input = "#npn-images-field .npn-upload-zone input[type='file']";
    document
      .querySelector(input)
      .addEventListener("click", (event) => event.preventDefault());

    await click("#npn-images-field .npn-upload-zone");
    assert
      .dom("#npn-images-field .npn-upload-zone__label")
      .hasText("Opening your files…", "the click shows on the page at once");

    // Not awaited: the upload is held open, so the page wouldn't settle.
    const changed = triggerEvent(input, "change", {
      files: [photo("heron.png")],
    });

    try {
      // The upload reaches the server after the colour-profile check.
      await waitUntil(() => finishUpload);

      assert
        .dom("#npn-images-field .npn-upload-zone")
        .hasClass("is-busy", "the zone stays, busy, while the photo uploads");
      assert
        .dom("#npn-images-field .npn-upload-zone__label")
        .hasText("Uploading heron.png…");
      assert.dom("#npn-images-field .npn-upload-zone__preview").exists();
    } finally {
      // Let the upload finish even if an assertion failed, so the test ends.
      finishUpload?.();
    }

    await changed;
    await settled();

    assert
      .dom("#npn-images-field .npn-image-form__image-row img")
      .exists("the uploaded photograph shows");
    assert
      .dom(".npn-photo-form__summary-thumb img")
      .exists("and appears in the preview card");
  });
});
