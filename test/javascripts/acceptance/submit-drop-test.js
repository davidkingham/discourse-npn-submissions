import {
  click,
  find,
  findAll,
  settled,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import sinon from "sinon";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import {
  acceptance,
  updateCurrentUser,
} from "discourse/tests/helpers/qunit-helpers";
import DraftServer from "../helpers/draft-server";

const ACTIONS = ".npn-image-form__actions";
const ZONE = ".npn-upload-zone";
const IMAGES = ".npn-image-form__image-row img";

// A real one-pixel PNG, so the browser can draw the thumbnail.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

// Drags something over an element, or drops it there. Resolves to whether the
// page took charge of it. If not, the browser opens a file that is dropped.
async function drag(type, target, { file, words, html }) {
  const dataTransfer = new DataTransfer();
  if (file) {
    dataTransfer.items.add(new File([PIXEL], file, { type: "image/png" }));
  }
  if (words) {
    dataTransfer.setData("text/plain", words);
  }
  if (html) {
    dataTransfer.setData("text/html", html);
  }
  // The rich editor asks the browser what is at this point.
  find(target).scrollIntoView({ block: "center", behavior: "instant" });
  const { left, top } = find(target).getBoundingClientRect();
  const event = new DragEvent(type, {
    dataTransfer,
    clientX: left + 5,
    clientY: top + 5,
    bubbles: true,
    cancelable: true,
  });
  find(target).dispatchEvent(event);
  await settled();
  return event.defaultPrevented;
}

// The photographs in the form, once there are as many as expected.
async function photographs(count) {
  await waitUntil(() => findAll(IMAGES).length === count);
  return findAll(IMAGES).map(({ alt }) => alt);
}

// A member who drags a photograph onto the page aims at the form, not at the
// box in it.
acceptance("NPN Submissions | Drop beside the box", function (needs) {
  const server = new DraftServer();

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_max_single_images: 5,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });
  needs.pretender((pretender, helper) => server.serve(pretender, helper));
  needs.hooks.beforeEach(() => server.reset());

  for (const type of [
    "image&form=new",
    "image&form=classic",
    "new_member_image",
    "introduction",
    "help",
  ]) {
    test(`${type}: a photograph dropped beside the box is added`, async function (assert) {
      await visit(`/submit?type=${type}`);

      assert.true(await drag("dragover", ACTIONS, { file: "heron.png" }));
      assert.dom(ZONE).hasClass("is-dragging", "the box shows where it goes");
      assert.true(await drag("drop", ACTIONS, { file: "heron.png" }));

      assert.deepEqual(await photographs(1), ["heron.png"]);
    });
  }

  test("a photograph dropped on the one already there is added", async function (assert) {
    await visit("/submit?type=image&form=new");
    await drag("drop", ACTIONS, { file: "heron.png" });
    await photographs(1);

    assert.true(await drag("dragover", IMAGES, { file: "reeds.png" }));
    assert.true(await drag("drop", IMAGES, { file: "reeds.png" }));
    assert.deepEqual(await photographs(2), ["heron.png", "reeds.png"]);
  });

  // Some browsers offer a picture that is dragged within the page as a file, too.
  test("one of the form's own photographs isn't added again", async function (assert) {
    await visit("/submit?type=image&form=new");
    await drag("drop", ACTIONS, { file: "heron.png" });
    await photographs(1);

    const picture = { file: "heron.png", html: "<img>" };
    assert.false(await drag("dragover", ACTIONS, picture));
    assert.dom(ZONE).doesNotHaveClass("is-dragging");
    assert.false(await drag("drop", ACTIONS, picture));
    assert.strictEqual(server.sent.length, 1);

    assert.true(await drag("dragover", ZONE, picture), "the box takes it");
  });

  test("the box comes into view for a file dropped far from it", async function (assert) {
    await visit("/submit?type=image&form=classic");
    const shown = sinon.spy(find(ZONE), "scrollIntoView");
    await drag("drop", ACTIONS, { file: "heron.png" });

    assert.true(shown.calledOnce);
  });

  test("a text box keeps its own drops, and leaves it a photograph", async function (assert) {
    updateCurrentUser({
      user_option: { composition_mode: USER_OPTION_COMPOSITION_MODES.rich },
    });
    await visit("/submit?type=image&form=new");
    const box = "#npn-field-feedback_requested";
    await waitFor(box);

    await drag("drop", box, { words: "Too bright?" });
    assert.dom(box).hasText("Too bright?");
    assert.deepEqual(server.sent, []);

    assert.false(
      await drag("dragover", "#npn-title", { words: "Reeds" }),
      "words on their way to the title are left to the browser"
    );

    assert.true(await drag("drop", box, { file: "heron.png" }));
    assert.dom(box).hasText("Too bright?");
    assert.deepEqual(await photographs(1), ["heron.png"]);
  });

  test("a project of photographs takes them in, not with the alternates", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:nth-child(1)");
    await drag("drop", ACTIONS, { file: "heron.png" });

    assert.deepEqual(await photographs(1), ["heron.png"]);
    assert.dom(".npn-image-form__number-badge").hasText("Image 1");
  });

  test("a project behind a link takes its topic image", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:nth-child(3)");
    await drag("drop", ACTIONS, { file: "heron.png" });

    assert.deepEqual(await photographs(1), ["heron.png"]);
  });

  // A PDF has two boxes, and only the member knows which one is meant.
  test("a file that nothing takes is refused, and the form stays", async function (assert) {
    await visit("/submit?type=project");
    assert.true(await drag("dragover", ACTIONS, { file: "heron.png" }));

    await click("#npn-project-method .npn-card:nth-child(2)");
    for (const place of [
      ACTIONS,
      "#npn-field-project_description",
      ".d-header",
    ]) {
      assert.true(await drag("drop", place, { file: "heron.png" }), place);
    }
    assert.deepEqual(server.sent, []);

    await drag("drop", "#npn-project-pdf", { file: "reeds.pdf" });
    await waitUntil(() => !find("#npn-project-pdf"));
    await drag("drop", ACTIONS, { file: "heron.png" });
    assert.deepEqual(await photographs(1), ["heron.png"], "one box is left");

    await visit("/");
    assert.false(
      await drag("dragover", ".d-header", { file: "heron.png" }),
      "the rest of the forum is left alone"
    );
  });

  test("while a project's PDF uploads, its other box asks to wait", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:nth-child(2)");
    server.holding = true;
    // Neither drop is over until the upload is.
    const drops = [drag("drop", "#npn-project-pdf", { file: "reeds.pdf" })];
    await waitUntil(() => server.uploads.length === 1);
    drops.push(drag("drop", ACTIONS, { file: "heron.png" }));

    const label = "#npn-project-representative-image .npn-upload-zone__label";
    const wait = "Please let the other upload finish first.";
    await waitUntil(() => find(label).textContent.trim() === wait);

    server.finish("reeds.pdf");
    assert.deepEqual(await Promise.all(drops), [true, true]);
    assert.dom(label).doesNotIncludeText(wait);
    assert.deepEqual(server.sent, ["reeds.pdf"]);
  });
});
