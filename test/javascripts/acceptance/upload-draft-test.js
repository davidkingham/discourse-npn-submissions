import {
  click,
  find,
  findAll,
  triggerEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import sinon from "sinon";
import { getOwnerWithFallback } from "discourse/lib/get-owner";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { savesSettled } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-draft-requests";
import DraftServer from "../helpers/draft-server";
import { FORMS } from "../helpers/ready-drafts";

const FILE_INPUT = ".npn-upload-zone input[type='file']";
const ZONE = ".npn-upload-zone";
const ROW = ".npn-image-form__image-row";
const NOTE = `${ROW} input[type='text'], ${ROW} textarea`;
const REMOVE = ".npn-image-form__remove";
const PICK_DRAFT = ".npn-image-form__draft-load";
const START_NEW = ".npn-image-form__start-new-button";
const DIALOG = ".dialog-body";
const TRY_AGAIN = ".dialog-footer .btn-primary";
const SUBMIT = ".npn-image-form__actions .btn-primary";

// A real one-pixel PNG, so the browser can draw the thumbnail.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(name) {
  return new File([PIXEL], name, { type: "image/png" });
}

// The test helpers wait for every request, so nothing here can be awaited with
// them while an upload is held open.
function choose(...files) {
  triggerEvent(FILE_INPUT, "change", { files: files.map(photo) });
}

function write(selector, value) {
  const element = typeof selector === "string" ? find(selector) : selector;
  element.value = value;
  element.dispatchEvent(new Event("input", { bubbles: true }));
}

function press(selector) {
  find(selector).click();
}

const previewButton = () =>
  findAll(".npn-image-form__actions .btn").find((button) =>
    button.textContent.includes("Preview Post")
  );

const shown = () =>
  findAll(`${ROW} img`).map((image) => image.getAttribute("alt"));

const inList = (title) =>
  findAll(PICK_DRAFT).find((button) => button.textContent.trim() === title);

async function open(title) {
  await waitUntil(() => inList(title));
  inList(title).click();
  await waitUntil(() => find("#npn-title").value === title);
}

// Lets the two minutes pass after which a file that doesn't move is given up.
function giveUpNow() {
  let waiting;
  const { setTimeout: realTimeout } = window;
  sinon
    .stub(window, "setTimeout")
    .callsFake((callback, ms, ...rest) =>
      ms === 120000 ? (waiting = callback) : realTimeout(callback, ms, ...rest)
    );
  return () => waiting();
}

// On a weak connection an upload can take minutes, and the member goes on
// working meanwhile. A photograph belongs to the draft it was chosen for, and
// joins it as it is by the time the upload is done.
acceptance("NPN Submissions | Upload into the right draft", function (needs) {
  const server = new DraftServer();
  const previews = [];

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_max_single_images: 5,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((pretender, helper) => {
    server.serve(pretender, helper);
    pretender.get("/npn-submissions/submissions/:id/edit", () =>
      helper.response({ submission: { id: 5, submission_type: "image" } })
    );
    pretender.post("/npn-submissions/preview", ({ requestBody }) => {
      previews.push(JSON.parse(requestBody));
      return helper.response({ cooked: "<p>Reeds</p>", tags: [] });
    });
  });

  needs.hooks.beforeEach(() => {
    server.reset();
    server.holding = true;
    previews.length = 0;
  });

  const uploading = (name) =>
    waitUntil(() => server.uploads.some((upload) => upload.name === name));
  const settledIn = (id, count) =>
    waitUntil(() => server.find(id)?.data.images?.length === count, {
      timeout: 5000,
    });

  for (const form of ["new", "classic"]) {
    const url = `/submit?type=image&form=${form}`;
    const draft = (title, more = {}) =>
      server.add({ submission_type: "image", title, data: {}, ...more });

    test(`${form} form: a note written meanwhile stays`, async function (assert) {
      await visit(url);
      choose("heron.png", "reeds.png", "frost.png");
      await uploading("heron.png");
      server.finish("heron.png");
      await uploading("reeds.png");
      server.finish("reeds.png");
      await uploading("frost.png");
      await waitUntil(() => shown().length === 2);
      write(findAll(NOTE)[0], "The wider frame");

      server.finish("frost.png");
      await waitUntil(() => shown().length === 3);
      assert.deepEqual(shown(), ["heron.png", "reeds.png", "frost.png"]);
      assert.dom(findAll(NOTE)[0]).hasValue("The wider frame");
    });

    test(`${form} form: a photograph removed meanwhile stays away`, async function (assert) {
      await visit(url);
      choose("heron.png", "reeds.png");
      await uploading("heron.png");
      server.finish("heron.png");
      await uploading("reeds.png");
      await waitFor(REMOVE);
      press(REMOVE);
      await waitUntil(() => shown().length === 0);

      server.finish("reeds.png");
      await waitUntil(() => shown().length > 0);
      assert.deepEqual(shown(), ["reeds.png"]);
    });

    test(`${form} form: the photograph goes to its own draft, not to the one opened since`, async function (assert) {
      const fog = draft("Fog", {
        images: [
          {
            id: 900,
            url: "/images/avatar.png",
            original_filename: "fog.png",
            note: "At dawn",
          },
        ],
        data: { images: [{ upload_id: 900, note: "At dawn" }] },
      });
      await visit(url);
      write("#npn-title", "Frost on the reeds");
      choose("heron.png", "reeds.png");
      await uploading("heron.png");
      server.finish("heron.png");
      await uploading("reeds.png");

      await open("Fog");
      const frost = server.drafts.find(({ title }) => title !== "Fog");
      assert.dom(SUBMIT).isEnabled("Fog isn't waiting for anything");
      assert.deepEqual(shown(), ["fog.png"]);

      server.finish("reeds.png");
      await settledIn(frost.id, 2);
      assert.deepEqual(server.photographs(frost.id), [
        "heron.png",
        "reeds.png",
      ]);
      assert.deepEqual(shown(), ["fog.png"]);
      assert.strictEqual(fog.data.images.length, 1);

      await open("Frost on the reeds");
      assert.deepEqual(shown(), ["heron.png", "reeds.png"]);
      assert.strictEqual(server.drafts.length, 2, "no draft was added");
    });

    test(`${form} form: back in its own draft before the upload is done`, async function (assert) {
      draft("Fog");
      await visit(url);
      write("#npn-title", "Frost on the reeds");
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");
      assert.dom(ZONE).doesNotHaveClass("is-busy");
      await open("Frost on the reeds");
      assert.dom(ZONE).hasClass("is-busy");

      server.finish("heron.png");
      await waitUntil(() => shown().length === 1);
      assert.dom(ZONE).doesNotHaveClass("is-busy");
    });

    test(`${form} form: a photograph chosen first becomes a draft of its own`, async function (assert) {
      const fog = draft("Fog");
      await visit(url);
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");
      assert.strictEqual(server.drafts.length, 1);

      server.finish("heron.png");
      await waitUntil(() => server.drafts.length === 2);
      const [, added] = server.drafts;
      assert.deepEqual(server.photographs(added.id), ["heron.png"]);
      assert.strictEqual(added.submission_type, "image");
      assert.deepEqual(fog.data, {}, "Fog is as it was");
      await waitUntil(() => findAll(PICK_DRAFT).length === 1);
      assert.dom(PICK_DRAFT).includesText("Untitled", "and the list offers it");
    });

    test(`${form} form: sent again, the photograph still goes to its own draft`, async function (assert) {
      const reeds = draft("Reeds");
      draft("Fog");
      await visit(url);
      await open("Reeds");
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");
      server.drop("heron.png");
      await waitFor(DIALOG);
      server.holding = false;
      press(TRY_AGAIN);
      await settledIn(reeds.id, 1);
      assert.deepEqual(server.photographs(reeds.id), ["heron.png"]);
      assert.deepEqual(shown(), []);
    });

    test(`${form} form: photographs for two drafts are lost at once`, async function (assert) {
      const reeds = draft("Reeds");
      const fog = draft("Fog");
      const frost = `Frost & "fog" <b>ice<b> &amp;.png`;
      await visit(url);
      await open("Reeds");
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");
      choose(frost);
      await uploading(frost);
      server.drop("heron.png");
      await waitFor(DIALOG);
      server.drop(frost);
      await waitUntil(() => find(DIALOG).textContent.includes(frost));
      assert.dom(DIALOG).includesText(`“heron.png”, “${frost}”`);
      assert.dom(`${DIALOG} b`).doesNotExist();

      server.holding = false;
      press(TRY_AGAIN);
      await settledIn(reeds.id, 1);
      await settledIn(fog.id, 1);
      assert.deepEqual(server.photographs(reeds.id), ["heron.png"]);
      assert.deepEqual(server.photographs(fog.id), [frost]);
    });

    test(`${form} form: a silent connection doesn't hold up every photograph`, async function (assert) {
      const giveUp = giveUpNow();
      await visit(url);
      choose("heron.png", "reeds.png", "frost.png");
      await uploading("heron.png");
      server.finish("heron.png");
      await uploading("reeds.png");
      giveUp();
      await waitFor(DIALOG);
      assert
        .dom(DIALOG)
        .includesText(
          "these 2 files finished uploading: “reeds.png”, “frost.png”"
        );
      assert.deepEqual(server.sent, ["heron.png", "reeds.png"]);
      assert.dom(ZONE).doesNotHaveClass("is-busy");

      server.holding = false;
      press(TRY_AGAIN);
      await waitUntil(() => shown().length === 3);
      assert.deepEqual(shown(), ["heron.png", "reeds.png", "frost.png"]);
    });

    test(`${form} form: Start New leaves the photograph to the draft before it`, async function (assert) {
      const frost = draft("Frost on the reeds");
      await visit(`${url}&draft=${frost.id}`);
      choose("heron.png");
      await uploading("heron.png");
      press(START_NEW);
      await waitUntil(() => find("#npn-title").value === "");

      server.finish("heron.png");
      await settledIn(frost.id, 1);
      assert.deepEqual(shown(), []);
      assert.strictEqual(server.drafts.length, 1);
    });

    test(`${form} form: the photograph still arrives when the member has left`, async function (assert) {
      const frost = draft("Frost on the reeds", {
        data: { fields: { feedback_requested: "Too bright?" } },
      });
      await visit(`${url}&draft=${frost.id}`);
      choose("heron.png");
      await uploading("heron.png");
      getOwnerWithFallback().lookup("service:router").transitionTo("/faq");
      await waitUntil(() => !find(ZONE));

      server.finish("heron.png");
      await settledIn(frost.id, 1);
      assert.strictEqual(frost.title, "Frost on the reeds");
      assert.strictEqual(
        frost.data.fields.feedback_requested,
        "Too bright?",
        "the draft's words are as they were"
      );
      assert.strictEqual(server.drafts.length, 1);
    });

    test(`${form} form: the last words, saved late, leave the photograph there`, async function (assert) {
      const frost = draft("Frost");
      await visit(`${url}&draft=${frost.id}`);
      choose("heron.png");
      await uploading("heron.png");
      server.online = false;
      write("#npn-title", "Frost on the reeds");
      const router = getOwnerWithFallback().lookup("service:router");
      router.transitionTo("/faq");
      await waitUntil(() => !find(ZONE));
      await savesSettled();

      server.online = true;
      server.finish("heron.png");
      await new Promise((resolve) => setTimeout(resolve, 100));
      window.dispatchEvent(new Event("online"));
      await settledIn(frost.id, 1);
      await savesSettled();
      assert.strictEqual(frost.title, "Frost on the reeds");
      assert.deepEqual(server.photographs(frost.id), ["heron.png"]);
      assert.strictEqual(server.drafts.length, 1);
    });

    test(`${form} form: the photograph follows the member to the other form`, async function (assert) {
      const other = form === "new" ? "classic" : "new";
      await visit(url);
      choose("heron.png");
      await uploading("heron.png");
      press(`.npn-image-form a[href*='form=${other}']`);
      await waitFor(`.npn-image-form a[href*='form=${form}']`);
      await waitUntil(() => find(ZONE).classList.contains("is-busy"));

      server.finish("heron.png");
      await waitUntil(() => shown().length === 1);
      await waitUntil(() => server.drafts[0].data.images.length === 1, {
        timeout: 5000,
      });
      assert.strictEqual(server.drafts.length, 1);
    });

    test(`${form} form: a discarded draft doesn't come back`, async function (assert) {
      draft("Fog");
      await visit(url);
      write("#npn-title", "Frost on the reeds");
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");
      server.discard(server.drafts[1].id);
      const saves = server.saves.length;

      server.finish("heron.png");
      await triggerEvent("#npn-title", "focus");
      assert.strictEqual(server.drafts.length, 1);
      assert.strictEqual(server.saves.length, saves);
      assert.deepEqual(shown(), []);
    });
  }

  for (const type of ["introduction", "new_member_image"]) {
    test(`${type}: the one photograph goes to its own draft`, async function (assert) {
      const fog = server.add({ submission_type: type, title: "Fog", data: {} });
      await visit(`/submit?type=${type}`);
      write("#npn-title", "Frost on the reeds");
      choose("heron.png");
      await uploading("heron.png");
      await open("Fog");

      server.finish("heron.png");
      const { id } = server.drafts[1];
      await settledIn(id, 1);
      assert.deepEqual(server.photographs(id), ["heron.png"]);
      assert.dom(ROW).doesNotExist();
      assert.deepEqual(fog.data, {});
    });
  }

  test("a project keeps its notes and its alternates apart", async function (assert) {
    await visit("/submit?type=project");
    press("#npn-project-method .npn-card:first-child");
    await waitFor(FILE_INPUT);
    choose("heron.png", "reeds.png");
    await uploading("heron.png");
    server.finish("heron.png");
    await uploading("reeds.png");
    await waitFor(NOTE);
    write(NOTE, "The opening");

    server.finish("reeds.png");
    await waitUntil(() => shown().length === 2);
    assert.dom(findAll(NOTE)[0]).hasValue("The opening");

    triggerEvent(findAll(FILE_INPUT)[1], "change", {
      files: [photo("heron.png")],
    });
    await uploading("heron.png");
    server.finish("heron.png");
    await waitFor(".npn-image-form__add-notice");
    assert.strictEqual(shown().length, 2, "an alternate can't repeat an image");
  });

  test("project form: a cover joins its draft in place of one that is gone", async function (assert) {
    const cover = "#npn-project-representative-image input[type='file']";
    const project = (title, more) =>
      server.add({
        submission_type: "project",
        title,
        data: { method: "url", ...more },
      });
    const reeds = project("Reeds", { representative_image_upload_id: 999 });
    project("Fog");
    await visit("/submit?type=project");
    const pick = async (title) => {
      await waitUntil(() => inList(title));
      inList(title).click();
      await waitUntil(() => find("#npn-project-title").value === title);
    };
    await pick("Reeds");
    await waitFor(cover);
    triggerEvent(cover, "change", { files: [photo("heron.png")] });
    await uploading("heron.png");
    await pick("Fog");

    const draftCover = () =>
      server.find(reeds.id).data.representative_image_upload_id;
    assert.strictEqual(draftCover(), 999);
    server.finish("heron.png");
    await waitUntil(() => draftCover() !== 999, { timeout: 5000 });
    assert.strictEqual(server.sent.at(-1), "heron.png");
  });

  test("project form: the pictures drawn for a preview join its draft", async function (assert) {
    server.holding = false;
    const [photograph] = FORMS.new_member_image.images;
    const project = server.add({
      ...FORMS.project,
      title: "Reeds",
      images: [photograph],
      data: {
        ...FORMS.project.data,
        method: "images",
        images: [{ upload_id: photograph.id, note: "" }],
      },
    });
    await visit("/submit?type=project");
    await click(PICK_DRAFT);

    await click(previewButton());
    await waitFor(".npn-preview-modal");
    const drawn = previews[0].data.hang_image_upload_id;
    assert.true(drawn > 0, "the hang was drawn");
    await waitUntil(
      () => server.find(project.id).data.hang_image_upload_id === drawn,
      { timeout: 5000 }
    );

    server.saves.length = 0;
    await click(".npn-preview-modal .modal-close");
    await click(previewButton());
    assert.strictEqual(previews.length, 2);
    assert.deepEqual(server.saves, [], "nothing new to save");
  });

  test("project form: the picture of another order joins its draft too", async function (assert) {
    server.holding = false;
    const [photograph] = FORMS.new_member_image.images;
    const { data } = FORMS.project;
    const project = (title, more) =>
      server.add({
        ...FORMS.project,
        title,
        images: [photograph, { ...photograph, id: 8 }],
        data: {
          ...data,
          method: "images",
          images: [{ upload_id: photograph.id }, { upload_id: 8 }],
          fields: { ...data.fields, project_intent: "gallery" },
          ...more,
        },
      });
    const preview = async () => {
      await visit("/submit?type=project");
      await click(PICK_DRAFT);
      await click(previewButton());
      await waitFor(".npn-preview-modal");
      return previews.at(-1).data;
    };
    const fog = project("Fog");
    const { hang_image_upload_id } = await preview();
    await visit("/about");
    server.discard(fog.id);

    // The picture of the main order is as it was.
    const reeds = project("Reeds", {
      hang_image_upload_id,
      hang: { orders: [{ ids: [8, photograph.id] }] },
    });
    const drawn = await preview();
    assert.strictEqual(drawn.hang_image_upload_id, hang_image_upload_id);
    assert.strictEqual(drawn.hang_order_image_upload_ids.length, 1);
    await waitUntil(
      () => server.find(reeds.id).data.hang_order_image_upload_ids?.length,
      { timeout: 5000 }
    );
  });
});
