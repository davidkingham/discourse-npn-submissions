import {
  click,
  fillIn,
  find,
  findAll,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import {
  acceptance,
  updateCurrentUser,
} from "discourse/tests/helpers/qunit-helpers";

// A box that hasn't moved for this long has stopped scrolling.
const SETTLED_MS = 300;

// Longer than a double click takes.
const READING_MS = 600;

// The classic form asks the same once a style and a focus are chosen.
const QUESTION_TARGETS = [
  "#npn-images-field input[type='file']",
  "#npn-title",
  "#npn-tags-field .select-kit-header",
  "#npn-field-feedback_requested",
];

// Each form, and where every row of its missing-items box should put the
// cursor, in the order the rows are listed.
const FORMS = [
  {
    name: "photo-first form",
    url: "/submit?type=image&form=new",
    targets: QUESTION_TARGETS,
  },
  {
    name: "Weekly Challenge",
    url: "/submit?type=weekly_challenge&form=new",
    targets: QUESTION_TARGETS,
  },
  {
    name: "classic form",
    url: "/submit?type=image&form=classic",
    targets: [
      "#npn-images-field input[type='file']",
      "#npn-title",
      "#npn-tags-field .select-kit-header",
      "#npn-style-cards .npn-card",
      "#npn-focus-cards .npn-card",
    ],
  },
  {
    name: "classic form, style and focus chosen",
    url: "/submit?type=image&form=classic",
    choose: [
      "#npn-style-cards .npn-card:nth-child(1)",
      "#npn-focus-cards .npn-card:nth-child(1)",
    ],
    targets: QUESTION_TARGETS,
  },
  {
    name: "project form",
    url: "/submit?type=project",
    targets: [
      "#npn-project-title",
      "#npn-project-method .npn-card",
      "#npn-field-project_description",
      "#npn-project-feedback-types .npn-card",
      "#npn-field-creative_direction",
      "#npn-field-feedback_requested",
      "#npn-project-intent .npn-card",
      "#npn-project-tags .select-kit-header",
    ],
  },
];

// The forms that list nothing beside their buttons, and where an early press
// goes: with nothing filled in, and once there is a title.
const FORMS_WITHOUT_A_LIST = [
  {
    name: "New Members Area",
    url: "/submit?type=new_member_image",
    targets: ["#npn-new-member-image-field input[type='file']"],
  },
  {
    name: "help request",
    url: "/submit?type=help",
    targets: ["#npn-title", "#npn-field-description"],
  },
  {
    name: "introduction",
    url: "/submit?type=introduction",
    targets: ["#npn-title", "#npn-field-about"],
  },
];

const UPLOAD = {
  id: 7,
  url: "/images/avatar.png",
  original_filename: "frosted-reeds.png",
};
const PDF = { id: 8, url: "/reeds.pdf", original_filename: "reeds.pdf" };

// Drafts with some of the media in place, and where the row for the rest, the
// first one listed, should put the cursor.
const PART_FILLED = [
  {
    name: "a PDF project without its topic image",
    url: "/submit?type=project",
    draft: { submission_type: "project", data: { method: "pdf" }, pdf: PDF },
    target: "#npn-project-media .npn-upload-zone input",
  },
  {
    name: "a link project without its topic image",
    url: "/submit?type=project",
    draft: {
      submission_type: "project",
      data: { method: "url", link_url: "https://example.com/reeds" },
    },
    target: "#npn-project-media .npn-upload-zone input",
  },
  {
    name: "a link project without its link",
    url: "/submit?type=project",
    draft: { submission_type: "project", data: { method: "url" } },
    target: "#npn-project-url",
  },
  {
    name: "a set of photographs that is one short",
    url: "/submit?type=weekly_challenge&form=new",
    draft: { submission_type: "weekly_challenge", images: [UPLOAD] },
    challenge: { image_limits: { min: 2, max: 4 } },
    target: "#npn-images-field .npn-upload-zone input",
  },
];

function submissionRoutes(
  server,
  helper,
  { drafts = [], challenge = null } = {}
) {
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
    helper.response({ challenge, between_challenges: false })
  );
  server.get("/npn-submissions/descriptive-tags", () =>
    helper.response({ constrained: false, tags: [] })
  );
}

const page = () => document.querySelector("#ember-testing-container");

// A phone's 390 by 660 pixels. The test page is drawn at half its size.
function onAPhone() {
  Object.assign(page().style, { width: "195px", height: "330px" });
}

// Whether all of a box is within the part of the page that shows. The test page
// scrolls in its own container, which can be taller than the browser window.
function showsFully(box) {
  const view = page().getBoundingClientRect();
  const { top, bottom } = box.getBoundingClientRect();
  return top >= view.top && bottom <= view.bottom;
}

// The editor and the page both go on scrolling after a click.
async function stopsMoving(box) {
  let top, movedAt;
  await waitUntil(
    () => {
      const now = box.getBoundingClientRect().top;
      if (now !== top) {
        top = now;
        movedAt = performance.now();
      }
      return performance.now() - movedAt > SETTLED_MS;
    },
    { timeout: 5000 }
  );
}

// A member reads the list of what is missing before the next press.
function readsTheList() {
  const since = performance.now();
  return waitUntil(() => performance.now() - since > READING_MS);
}

// A button under the form, scrolled to where a member presses it.
function buttonBelow(label) {
  const button = findAll(".npn-image-form__actions .btn").find(
    ({ textContent }) => textContent.trim().startsWith(label)
  );
  button.scrollIntoView({ block: "end", behavior: "instant" });
  return button;
}

// What an early Submit or a click on a question does on the critique forms,
// with members writing in either editor. The rich editor is an editable <div>
// carrying the field's id. The Markdown editor is a <textarea>.
["rich", "markdown"].forEach((mode) => {
  acceptance(
    `NPN Submissions | Submit form focus | ${mode} editor`,
    function (needs) {
      needs.user({ can_npn_submit: true });
      needs.settings({
        npn_submissions_enabled: true,
        npn_submissions_new_image_form_enabled: true,
        npn_submissions_new_image_form_default: true,
        npn_submissions_ai_tag_suggestions_enabled: false,
      });

      needs.pretender((server, helper) => submissionRoutes(server, helper));

      needs.hooks.beforeEach(() => {
        updateCurrentUser({
          user_option: {
            composition_mode: USER_OPTION_COMPOSITION_MODES[mode],
          },
        });
      });

      needs.hooks.afterEach(() => page().removeAttribute("style"));

      FORMS.forEach(({ name, url, choose = [], targets }) => {
        test(`${name}: each missing item puts the cursor in its field`, async function (assert) {
          await visit(url);
          for (const card of choose) {
            await click(card);
          }
          await click(".npn-image-form__actions .btn-primary");

          const rows = findAll(".npn-image-form__validation-link");
          assert.strictEqual(
            rows.length,
            targets.length,
            "every row is covered"
          );

          await readsTheList();
          for (const [i, row] of rows.entries()) {
            await click(row);
            assert.dom(targets[i]).isFocused(row.textContent.trim());
          }
        });
      });

      test("a missing item brings its box fully into view", async function (assert) {
        await visit("/submit?type=image&form=new");
        await click(".npn-image-form__actions .btn-primary");
        const box = find("#npn-field-feedback_requested");
        // The room kept for the site header comes from the header's place in the
        // browser window, which means nothing inside the test page's container.
        box.closest(".d-editor").style.scrollMargin = "0";

        const row = findAll(".npn-image-form__validation-link").at(-1);
        await readsTheList();
        row.scrollIntoView({ block: "end" });
        assert.false(showsFully(box), "the box starts out of view");
        await click(row);

        await stopsMoving(box);
        assert.true(showsFully(box));
      });

      // The box says what's missing at the first press, and would say nothing
      // new at the next one.
      [
        ["photo-first form", "/submit?type=image&form=new"],
        ["classic form", "/submit?type=image&form=classic"],
        ["project form", "/submit?type=project"],
      ].forEach(([name, url]) => {
        ["Submit", "Preview Post"].forEach((label) => {
          test(`${name}: ${label} pressed again goes to the first missing item`, async function (assert) {
            await visit(url);
            await click(buttonBelow(label));
            await readsTheList();
            const row = find(".npn-image-form__validation-link");
            await click(row);
            const first = document.activeElement;
            const box = first.closest(".npn-upload-zone") ?? first;
            box.style.scrollMargin = "0";

            await stopsMoving(box);
            const button = buttonBelow(label);
            assert.false(showsFully(box), "the item starts out of view");
            await click(button);
            await stopsMoving(box);

            assert.dom(first).isFocused();
            assert.true(showsFully(box), "the page went to it");
          });

          // The list can take the button's place, and gets the second click then.
          test(`${name}: a double click on ${label} stays at the list`, async function (assert) {
            await visit(url);
            const button = buttonBelow(label);
            const first = click(button);
            const row = await waitFor(".npn-image-form__validation-link");
            const missing = document.activeElement;
            await Promise.all([first, click(button), click(row)]);
            await stopsMoving(button);

            assert.false(
              showsFully(missing),
              "the first missing item stays out of view"
            );
          });
        });
      });

      FORMS_WITHOUT_A_LIST.forEach(({ name, url, targets }) => {
        ["Post", "Preview"].forEach((label) => {
          test(`${name}: ${label} goes to the first missing item on a phone`, async function (assert) {
            onAPhone();
            await visit(url);

            for (const target of targets) {
              const field = find(target);
              const box = field.closest(".npn-upload-zone, .d-editor") ?? field;
              box.style.scrollMargin = "0";

              for (const press of ["first", "second"]) {
                const button = buttonBelow(label);
                assert.false(showsFully(box), `${target} starts out of view`);
                await click(button);
                await stopsMoving(box);

                assert.dom(target).isFocused(`${press} press`);
                assert.true(showsFully(box), `${press} press goes to it`);
              }
              await fillIn("#npn-title", "Reeds");
            }
          });
        });
      });

      test("the whole row of a missing item is clickable", async function (assert) {
        await visit("/submit?type=image&form=new");
        await click(".npn-image-form__actions .btn-primary");

        for (const row of findAll(".npn-image-form__validation-link")) {
          const item = row.closest("li");
          item.scrollIntoView({ block: "center" });
          const { left, right, top, bottom } = item.getBoundingClientRect();
          // The bullet, the space after the words, and just inside the edges.
          [
            [left - 8, (top + bottom) / 2],
            [right - 2, (top + bottom) / 2],
            [right - 2, top + 1],
            [right - 2, bottom - 1],
          ].forEach(([x, y]) =>
            assert.strictEqual(document.elementFromPoint(x, y), row)
          );
        }
      });
    }
  );
});

PART_FILLED.forEach(({ name, url, draft, challenge, target }) => {
  acceptance(`NPN Submissions | Submit form focus | ${name}`, function (needs) {
    needs.user({ can_npn_submit: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_new_image_form_enabled: true,
      npn_submissions_new_image_form_default: true,
      npn_submissions_ai_tag_suggestions_enabled: false,
    });
    needs.pretender((server, helper) =>
      submissionRoutes(server, helper, {
        drafts: [{ id: 1, title: "Reeds", ...draft }],
        challenge,
      })
    );

    test("its row goes to what is missing", async function (assert) {
      await visit(url);
      await click(".npn-image-form__draft-load");
      await click(".npn-image-form__actions .btn-primary");
      await readsTheList();
      await click(".npn-image-form__validation li:first-child button");

      assert.dom(target).exists({ count: 1 }).isFocused();
    });
  });
});
