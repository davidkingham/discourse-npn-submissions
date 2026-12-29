import {
  click,
  fillIn,
  findAll,
  triggerEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const TITLE = "#npn-title, #npn-project-title";
const ZONE = ".npn-upload-zone";
const FILE_INPUT = `${ZONE} input[type='file']`;
const ROW = ".npn-image-form__image-row";
const DIALOG = ".dialog-body";
const TRY_AGAIN = ".dialog-footer .btn-primary";
const CANCEL = ".dialog-footer .btn-default";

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

// Core's ajax() never settles when a request can't get out, unless it is told
// to. The forms then said "Uploading…" until the member reloaded the page.
acceptance("NPN Submissions | Upload without a connection", function (needs) {
  const network = {};

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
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
    server.post("/uploads.json", (request) => {
      network.sent += 1;
      if (!network.online) {
        // What the browser does when the connection drops.
        setTimeout(() => request.onerror(new Event("error")));
        return new Promise(() => {});
      }
      return helper.response({
        id: network.sent,
        url: "/images/discourse-logo-sketch-small.png",
        short_url: "upload://heron.png",
        original_filename: "heron.png",
        filesize: 1000,
        width: 300,
        height: 200,
      });
    });
  });

  needs.hooks.beforeEach(() => {
    network.online = false;
    network.sent = 0;
  });

  for (const [form, url, start] of [
    ["the photo form", "/submit?type=image&form=new"],
    ["the classic image form", "/submit?type=image&form=classic"],
    ["the Weekly Challenge", "/submit?type=weekly_challenge"],
    ["the New Members Area", "/submit?type=new_member_image"],
    ["an introduction", "/submit?type=introduction"],
    ["a help request", "/submit?type=help"],
    [
      "a project",
      "/submit?type=project",
      "#npn-project-method .npn-card:first-child",
    ],
  ]) {
    test(`${form} says so, keeps the writing and takes the file again`, async function (assert) {
      await visit(url);
      if (start) {
        await click(start);
      }
      await fillIn(TITLE, "Frost on the reeds");
      await triggerEvent(FILE_INPUT, "change", { files: [photo()] });
      await waitFor(DIALOG);

      assert
        .dom(DIALOG)
        .includesText(
          "The connection dropped before “heron.png” finished uploading"
        );
      assert.dom(ZONE).doesNotHaveClass("is-busy");
      assert.dom(FILE_INPUT).isEnabled("the zone takes a file again");

      await click(CANCEL);
      assert.dom(TITLE).hasValue("Frost on the reeds");

      await triggerEvent(FILE_INPUT, "change", { files: [photo()] });
      await waitFor(DIALOG);
      network.online = true;
      await click(TRY_AGAIN);
      await waitFor(ROW);
      assert.dom(ROW).exists({ count: 1 });
      assert.dom(DIALOG).doesNotExist();
      assert.dom(TITLE).hasValue("Frost on the reeds");
    });
  }

  test("a batch keeps going and leaves out what didn't upload", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:first-child");
    await triggerEvent(FILE_INPUT, "change", {
      files: [photo("heron.png"), photo("reeds.png")],
    });
    await waitFor(DIALOG);

    assert.dom(DIALOG).exists({ count: 1 }, "one message, not one per file");
    assert
      .dom(DIALOG)
      .includesText(
        "before these 2 files finished uploading: “heron.png”, “reeds.png”."
      );
    assert.strictEqual(network.sent, 2);
    assert.dom(ZONE).doesNotHaveClass("is-busy");

    network.online = true;
    await click(TRY_AGAIN);
    await waitUntil(() => findAll(ROW).length === 2);
    assert.strictEqual(network.sent, 4);
  });
});
