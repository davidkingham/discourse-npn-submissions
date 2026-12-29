import {
  click,
  currentURL,
  fillIn,
  focus,
  settled,
  triggerEvent,
  triggerKeyEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { FORMS } from "../helpers/ready-drafts.js";

const ACTIONS = ".npn-image-form__actions";
const SUBMIT = `${ACTIONS} .btn-primary`;
const MODAL = ".npn-preview-modal";
const DIALOG = ".dialog-body";

const button = (label) =>
  [...document.querySelectorAll(`${ACTIONS} .btn`)].find((element) =>
    element.textContent.includes(label)
  );
const frame = () => new Promise((done) => requestAnimationFrame(done));
const preview = () => button("Preview Post");
const saveDraft = () => button("Save draft");
const title = () => document.querySelector(".npn-image-form input[type=text]");

// A browser takes the focus away from a button that is turned off. The member's
// next Tab then starts at the top of the page.
acceptance(
  "NPN Submissions | Submit form | keyboard's place",
  function (needs) {
    // What reached the forum, in order. While `forum.slow` has an array for a kind
    // of request, each of those waits in it for the test to let it through.
    const forum = {};
    const slowly = (kind, answer) => {
      const waiting = forum.slow[kind];
      return waiting
        ? new Promise((resolve) => waiting.push(() => resolve(answer())))
        : answer();
    };

    needs.user({ can_npn_submit: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_new_image_form_enabled: true,
      npn_submissions_ai_tag_suggestions_enabled: false,
    });

    needs.pretender((server, helper) => {
      server.get("/npn-submissions/drafts", () =>
        slowly("list", () => helper.response({ drafts: forum.drafts }))
      );
      server.put("/npn-submissions/drafts/:id", (request) => {
        const words = JSON.parse(request.requestBody);
        return slowly("save", () => {
          forum.log.push("saved");
          return helper.response({ submission: { ...words, id: 1 } });
        });
      });
      server.post("/npn-submissions/preview", async () => {
        forum.log.push("previewed");
        // Long enough for the browser to notice a button that was turned off.
        await frame();
        await frame();
        return slowly("preview", () =>
          helper.response({ cooked: "<p>Frost</p>", tags: [] })
        );
      });
      server.post("/npn-submissions/submissions", () => {
        if (forum.refusing) {
          forum.log.push("refused");
          return helper.response(422, { errors: ["That title is too short."] });
        }
        forum.log.push("posted");
        return helper.response({ submission: { topic_url: "/t/280" } });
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

    async function openForm(name, others = []) {
      Object.assign(forum, {
        log: [],
        slow: {},
        refusing: false,
        drafts: [
          { id: 1, title: "Frost on the reeds", ...FORMS[name] },
          ...others,
        ],
      });
      await visit(`/submit?type=${name}`);
      await click(".npn-image-form__draft-load");
    }

    // For the draft that a member opens while the forum is slow.
    const another = (name) => ({
      ...FORMS[name],
      id: 2,
      title: "Not finished yet",
    });
    const openAnother = () =>
      document.querySelector(".npn-image-form__draft-load").click();

    // `press` leads to a request of this kind. Does `presses` while it is on its
    // way, and then lets it through, also when one of them failed.
    async function during(kind, press, presses) {
      forum.slow[kind] = [];
      press();
      await waitUntil(() => forum.slow[kind].length === 1);
      try {
        await presses();
      } finally {
        const [finish] = forum.slow[kind];
        delete forum.slow[kind];
        finish();
        await settled();
      }
    }

    async function duringSave(presses) {
      forum.log = [];
      await during("save", () => saveDraft().click(), presses);
    }

    for (const name of Object.keys(FORMS)) {
      test(`${name}: back at Preview Post after the preview`, async function (assert) {
        await openForm(name);
        await focus(preview());
        await triggerKeyEvent(preview(), "keydown", "Enter");
        assert.dom(MODAL).exists();

        await triggerKeyEvent(document.activeElement, "keydown", "Escape");
        assert.dom(MODAL).doesNotExist();
        assert.dom(preview()).isFocused();
      });

      test(`${name}: a press during a save waits for it`, async function (assert) {
        await openForm(name);
        await focus(preview());
        await duringSave(async () => {
          assert.dom(preview()).isEnabled().isFocused();
          assert.dom(saveDraft()).isEnabled();
          assert.dom(SUBMIT).isEnabled();

          preview().click();
          preview().click();
          await waitFor(`${ACTIONS} .btn.is-loading[aria-busy]`);
          assert.deepEqual(forum.log, []);
        });
        assert.dom(MODAL).exists();
        assert.deepEqual(forum.log, ["saved", "previewed"]);

        await click(`${MODAL} .modal-close`);
        await duringSave(async () => {
          document.querySelector(SUBMIT).click();
          document.querySelector(SUBMIT).click();
          await waitFor(`${SUBMIT}.is-loading`);
          assert.deepEqual(forum.log, []);
        });
        assert.true(currentURL().startsWith("/t/"), "at the post");
        assert.deepEqual(forum.log, ["saved", "saved", "posted"]);
      });

      test(`${name}: no preview of a draft that isn't shown any more`, async function (assert) {
        await openForm(name, [another(name)]);
        await during(
          "preview",
          () => preview().click(),
          () => {
            openAnother();
            return waitUntil(() => title().value === "Not finished yet");
          }
        );
        assert.dom(MODAL).doesNotExist();
        assert.dom(preview()).isEnabled().doesNotHaveClass("is-loading");
      });
    }

    test("Submit doesn't post a draft that is opened meanwhile", async function (assert) {
      await openForm("help", [another("help")]);
      fillIn(title(), "Frost at dawn");
      // The form's own words are saved before it shows the other draft.
      await during("save", openAnother, () => {
        document.querySelector(SUBMIT).click();
        return waitFor(`${SUBMIT}.is-loading`);
      });
      assert.dom(title()).hasValue("Not finished yet");
      assert.false(forum.log.includes("posted"));
      assert.dom(SUBMIT).isEnabled().doesNotHaveClass("is-loading");
    });

    test("the preview closes when another draft opens under it", async function (assert) {
      await openForm("help", [another("help")]);
      await during("list", openAnother, () => {
        preview().click();
        return waitFor(MODAL);
      });
      assert.dom(title()).hasValue("Not finished yet");
      assert.dom(MODAL).doesNotExist();
    });

    test("an old preview posts nothing after Start New", async function (assert) {
      await openForm("help");
      fillIn(title(), "Frost at dawn");
      await during(
        "preview",
        () => preview().click(),
        () => {
          document.querySelector(".npn-image-form__start-new-button").click();
          return waitFor(DIALOG);
        }
      );
      await click(".dialog-footer .btn-primary");
      assert.dom(title()).hasNoValue();
      assert.dom(MODAL).exists();

      await click(`${MODAL} .btn-primary`);
      assert.dom(MODAL).doesNotExist();
      assert.false(forum.log.includes("posted"));
    });

    test("no preview once the member has left", async function (assert) {
      await openForm("help");
      await duringSave(async () => {
        preview().click();
        await waitFor(`${ACTIONS} .btn.is-loading[aria-busy]`);
        visit("/latest");
        await waitUntil(() => currentURL() === "/latest");
      });
      assert.dom(MODAL).doesNotExist();
      assert.false(forum.log.includes("previewed"));
    });

    test("back at Submit when the forum turns it down", async function (assert) {
      await openForm("help");
      forum.refusing = true;
      await focus(SUBMIT);
      await triggerKeyEvent(SUBMIT, "keydown", "Enter");
      assert.dom(DIALOG).includesText("That title is too short.");

      await click(".dialog-footer .btn-primary");
      assert.dom(SUBMIT).isFocused();
    });

    test("two presses in the preview post once", async function (assert) {
      await openForm("help");
      await click(preview());
      const submit = document.querySelector(`${MODAL} .btn-primary`);
      submit.click();
      submit.click();
      await settled();
      assert.true(currentURL().startsWith("/t/"), "at the post");
      assert.deepEqual(forum.log, ["previewed", "saved", "posted"]);
    });

    test("Enter held down is one press", async function (assert) {
      await openForm("help");
      await triggerEvent(preview(), "keydown", { key: "Enter", repeat: true });
      assert.deepEqual(forum.log, []);
      await triggerEvent(preview(), "keydown", { key: "Enter" });
      assert.deepEqual(forum.log, ["previewed"]);
    });
  }
);
