import {
  blur,
  click,
  currentURL,
  fillIn,
  find,
  focus,
  triggerEvent,
  triggerKeyEvent,
  visit,
} from "@ember/test-helpers";
import { test } from "qunit";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import {
  acceptance,
  updateCurrentUser,
} from "discourse/tests/helpers/qunit-helpers";

const DRAFTS = ".npn-image-form__drafts";
const PICK_DRAFT = ".npn-image-form__draft-load";
const SUBMIT = ".npn-image-form__actions .btn-primary";

// Every form, and what its drafts are filed under.
const FORMS = [
  ["project", "/submit?type=project"],
  ["image", "/submit?type=image&form=new"],
  ["image", "/submit?type=image&form=classic"],
  ["weekly_challenge", "/submit?type=weekly_challenge&form=new"],
  ["introduction", "/submit?type=introduction"],
  ["new_member_image", "/submit?type=new_member_image"],
  ["help", "/submit?type=help"],
];

// The server's drafts, so that what one form saves the next one lists.
let drafts;
let nextId;

function serve(needs) {
  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_new_image_form_default: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
    max_attachment_size_kb: 5120,
  });
  needs.pretender((server, helper) => {
    const store = (draft, request) => {
      Object.assign(draft, JSON.parse(request.requestBody));
      return helper.response({ submission: draft });
    };
    server.get("/npn-submissions/drafts", () => helper.response({ drafts }));
    server.post("/npn-submissions/drafts", (request) => {
      drafts.unshift({ id: nextId++ });
      return store(drafts[0], request);
    });
    server.put("/npn-submissions/drafts/:id", (request) =>
      store(
        drafts.find(({ id }) => id === Number(request.params.id)),
        request
      )
    );
    server.delete("/npn-submissions/drafts/:id", (request) => {
      drafts = drafts.filter(({ id }) => id !== Number(request.params.id));
      return helper.response({ success: "OK" });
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
  });
  needs.hooks.beforeEach(() => {
    drafts = [];
    nextId = 1;
  });
}

function saved(type, title, data = {}) {
  drafts.unshift({ id: nextId++, submission_type: type, title, data });
}

acceptance("NPN Submissions | Submit form | coming back", function (needs) {
  serve(needs);

  FORMS.forEach(([type, url]) => {
    test(`${url} opens with the saved draft on show`, async function (assert) {
      saved(type, "Frosted reeds");
      await visit(url);

      assert.dom(DRAFTS).hasAttribute("open");
      assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Frosted reeds");
      assert
        .dom("#npn-project-title, #npn-title, #npn-intro-title")
        .hasNoValue("the form isn't filled in by itself");

      drafts[0].title = "Frosted reeds, as another tab left them";
      await click(PICK_DRAFT);
      assert
        .dom("#npn-project-title, #npn-title, #npn-intro-title")
        .hasValue("Frosted reeds, as another tab left them");
    });
  });

  test("the Weekly Challenge form finds a draft saved in a break week, and enters it", async function (assert) {
    saved("image", "Ten from 2026");
    await visit("/submit?type=weekly_challenge&form=new");

    assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Ten from 2026");
    await click(PICK_DRAFT);
    assert.dom("#npn-title").hasValue("Ten from 2026");

    await fillIn("#npn-title", "Ten from 2026, picked");
    await blur("#npn-title");
    await click(".npn-image-form__actions .btn-default:last-of-type");
    assert.strictEqual(
      drafts.find(({ id }) => id === 1).submission_type,
      "weekly_challenge",
      "it is saved as an entry from now on"
    );
  });

  test("the Image for Critique form doesn't list Weekly Challenge drafts", async function (assert) {
    saved("weekly_challenge", "Ten from 2026");
    await visit("/submit?type=image&form=new");

    assert.dom(PICK_DRAFT).doesNotExist();
  });

  test("a draft that is gone by now says so", async function (assert) {
    saved("project", "Frosted reeds");
    saved("project", "Night herons");
    await visit("/submit?type=project");
    await fillIn("#npn-project-title", "Ice");
    drafts = drafts.filter(({ title }) => title !== "Frosted reeds");
    await click(`${DRAFTS} li:nth-child(2) ${PICK_DRAFT}`);

    assert.dom(".dialog-body").includesText("posted or discarded");
    await click(".dialog-footer .btn-primary");
    assert.dom("#npn-project-title").hasValue("Ice");
    assert.dom(DRAFTS).hasAttribute("open");
    assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Night herons");
  });

  test("picking a draft folds the list away", async function (assert) {
    saved("project", "Frosted reeds");
    saved("project", "Night herons");
    await visit("/submit?type=project");
    await click(`${DRAFTS} li:nth-child(2) ${PICK_DRAFT}`);

    assert.dom("#npn-project-title").hasValue("Frosted reeds");
    assert.dom(DRAFTS).doesNotHaveAttribute("open");
  });

  test("moving to another image form with a draft keeps the list folded", async function (assert) {
    saved("image", "Night herons");
    saved("image", "Frosted reeds");
    await visit("/submit?type=image&form=classic&draft=2");

    assert.dom("#npn-title").hasValue("Frosted reeds");
    assert.dom(DRAFTS).doesNotHaveAttribute("open");
  });

  test("switching forms files the draft under the type it has now", async function (assert) {
    saved("image", "Frosted reeds");
    await visit("/submit?type=image&form=new");
    await click(PICK_DRAFT);
    // As when it was begun for a Weekly Challenge that is over by now.
    drafts[0].submission_type = "weekly_challenge";
    await click(".npn-image-form a[href*='form=classic']");

    assert.true(currentURL().includes("form=classic"));
    assert.dom("#npn-title").hasValue("Frosted reeds");
  });

  test("Start New stays empty after a draft was carried to another form", async function (assert) {
    saved("image", "Frosted reeds");
    await visit("/submit?type=image&form=classic&draft=1");
    await click(".npn-image-form__start-new .btn");

    assert.dom("#npn-title").hasNoValue();
    assert.dom(DRAFTS).hasAttribute("open");
  });

  test("words typed just before leaving are kept", async function (assert) {
    await visit("/submit?type=project");
    // fillIn waits for the autosave, so this types and leaves in one go.
    const title = find("#npn-project-title");
    title.value = "Frosted reeds";
    title.dispatchEvent(new Event("input", { bubbles: true }));
    await visit("/submit?type=help");
    assert.dom(DRAFTS).doesNotExist("another form's draft isn't offered here");

    await visit("/submit?type=project");
    assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Frosted reeds");
    assert.dom(DRAFTS).hasAttribute("open");
  });

  test("going straight to a fresh form lists the one just left", async function (assert) {
    await visit("/submit?type=image&form=new");
    const title = find("#npn-title");
    title.value = "Frosted reeds";
    title.dispatchEvent(new Event("input", { bubbles: true }));
    await visit("/submit?type=image&form=classic");

    assert.dom("#npn-title").hasNoValue();
    assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Frosted reeds");
  });

  test("picking a draft keeps what was begun, and shows each as it was left", async function (assert) {
    saved("project", "Frosted reeds");
    await visit("/submit?type=project");
    const title = find("#npn-project-title");
    title.value = "Night herons";
    title.dispatchEvent(new Event("input", { bubbles: true }));
    await click(PICK_DRAFT);
    assert.dom("#npn-project-title").hasValue("Frosted reeds");

    await fillIn("#npn-project-title", "Frosted reeds at dawn");
    assert.dom(PICK_DRAFT).exists({ count: 1 }).hasText("Night herons");
    await click(PICK_DRAFT);
    assert.dom("#npn-project-title").hasValue("Night herons");
    assert.dom(PICK_DRAFT).hasText("Frosted reeds at dawn");
    assert.strictEqual(drafts.length, 2);
  });

  test("a draft is only discarded once confirmed", async function (assert) {
    const title = `Frost & "fog" <b>reeds</b> <script>ice</script> &amp;`;
    saved("project", title);
    await visit("/submit?type=project");
    await click(`${DRAFTS} .btn-flat`);
    assert.dom(".dialog-body").includesText(`Discard “${title}”?`);
    assert.dom(".dialog-body b, .dialog-body script").doesNotExist();
    assert.strictEqual(drafts.length, 1);

    await click(".dialog-footer .btn-danger");
    assert.dom(DRAFTS).doesNotExist();
    assert.strictEqual(drafts.length, 0);
  });

  [
    "/submit?type=project",
    "/submit?type=image&form=new",
    "/submit?type=image&form=classic",
  ].forEach((url) => {
    test(`${url} opens Ask for Help in a new tab`, async function (assert) {
      await visit(url);
      assert
        .dom(".npn-image-form a[href='/submit?type=help']")
        .hasAttribute("target", "_blank");
    });
  });
});

acceptance("NPN Submissions | Submit form | shortcuts", function (needs) {
  serve(needs);

  // "g" then "l" goes to the latest topics.
  async function typeGL() {
    await triggerKeyEvent(document, "keypress", "G");
    await triggerKeyEvent(document, "keypress", "L");
  }

  test("one-letter shortcuts are off on a form and back after it", async function (assert) {
    await visit("/submit?type=project");
    await typeGL();
    assert.strictEqual(currentURL(), "/submit?type=project");

    await visit("/submit?type=help");
    await typeGL();
    assert.strictEqual(currentURL(), "/submit?type=help", "nor on the next");

    await visit("/submit");
    await typeGL();
    assert.strictEqual(currentURL(), "/latest", "they are back");
  });
});

acceptance("NPN Submissions | Submit form | first press", function (needs) {
  serve(needs);
  needs.hooks.beforeEach(() =>
    updateCurrentUser({
      user_option: { composition_mode: USER_OPTION_COMPOSITION_MODES.markdown },
    })
  );

  // The button a press starts on has to be the one it ends on, or the browser
  // makes no click of it. In between, the Markdown box reports its change.
  async function staysPut(assert, box, target) {
    const pressed = find(target);
    await focus(box);
    await triggerEvent(pressed, "mousedown");
    await triggerEvent(box, "change");
    await blur(box);
    assert.true(pressed.isConnected, `${target} is still the same button`);
  }

  test("a press right after writing lands", async function (assert) {
    const box = "#npn-field-project_description";
    await visit("/submit?type=project");
    await fillIn(box, "Reeds on a frozen pond.");
    await staysPut(assert, box, "#npn-project-intent .npn-card");
    await staysPut(assert, box, "#npn-project-feedback-types .npn-card");

    await click(SUBMIT);
    await staysPut(assert, box, ".npn-image-form__validation-link");
  });

  test("so does one in the layout of a project's photographs", async function (assert) {
    const box = "#npn-field-project_description";
    saved("project", "Night herons", {
      method: "images",
      fields: { project_intent: "gallery" },
    });
    drafts[0].images = [1, 2].map((id) => ({
      id,
      url: "/images/d-logo-sketch.png",
      width: 300,
      height: 200,
    }));
    await visit("/submit?type=project");
    await click(PICK_DRAFT);
    await fillIn(box, "Reeds on a frozen pond.");
    await staysPut(assert, box, ".npn-hang-editor__option");
    await staysPut(assert, box, ".npn-hang-wall__print");
  });

  ["new", "classic"].forEach((form) => {
    test(`so does one in the ${form} image form's list of what is missing`, async function (assert) {
      await visit(`/submit?type=image&form=${form}`);
      if (form === "classic") {
        await click("#npn-style-cards .npn-card");
        await click("#npn-focus-cards .npn-card");
      }
      await click(SUBMIT);
      await fillIn("#npn-field-feedback_requested", "Is the horizon too high?");
      await staysPut(
        assert,
        "#npn-field-feedback_requested",
        ".npn-image-form__validation-link"
      );
    });
  });
});

acceptance(
  "NPN Submissions | Project form | what is missing",
  function (needs) {
    serve(needs);

    const card = (number) =>
      `#npn-project-method .npn-card:nth-child(${number})`;
    const missing = () =>
      [...document.querySelectorAll(".npn-image-form__validation-link")].map(
        (row) => row.textContent.trim()
      );
    const errors = () =>
      [
        ...document.querySelectorAll("#npn-project-media .npn-field__error"),
      ].map((error) => error.textContent.trim());

    test("the cards say what a PDF or a link needs", async function (assert) {
      await visit("/submit?type=project");
      assert.dom(card(2)).includesText("up to 5 MB").includesText("one image");
      assert.dom(card(3)).includesText("one image");
    });

    test("a PDF project names each missing thing", async function (assert) {
      await visit("/submit?type=project");
      await click(card(2));
      await click(SUBMIT);

      assert.true(missing().includes("Project PDF"));
      assert.true(missing().includes("Representative Image"));
      assert.deepEqual(errors(), [
        "Add your PDF to continue.",
        "Add a Representative Image to continue.",
      ]);
    });

    test("a link project names each missing thing", async function (assert) {
      await visit("/submit?type=project");
      await click(card(3));
      await click(SUBMIT);
      assert.true(missing().includes("URL to your project"));
      assert.true(missing().includes("Representative Image"));
      assert.strictEqual(errors().length, 2);

      await fillIn("#npn-project-url", "coming soon");
      assert.true(errors()[0].includes("isn’t a web address"));

      await fillIn("#npn-project-url", "example.com/reeds");

      assert.dom("#npn-project-url").hasValue("https://example.com/reeds");
      assert.false(missing().includes("URL to your project"));
      assert.deepEqual(errors(), ["Add a Representative Image to continue."]);
      assert.strictEqual(drafts[0].data.link_url, "https://example.com/reeds");
    });
  }
);
