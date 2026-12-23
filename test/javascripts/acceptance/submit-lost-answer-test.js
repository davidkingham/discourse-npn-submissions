import {
  click,
  currentURL,
  fillIn,
  triggerEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const SUBMIT = ".npn-image-form__actions .btn-primary";
const PREVIEW = ".npn-image-form__actions .btn-default:nth-child(2)";
const NOTE = ".npn-unanswered";
const DIALOG = ".dialog-body";
const CLOSE_DIALOG = ".dialog-footer .btn-primary";

const PHOTOGRAPH = {
  id: 7,
  url: "/images/avatar.png",
  original_filename: "frosted-reeds.png",
};
const IMAGE = {
  submission_type: "image",
  critique_style: "standard",
  images: [PHOTOGRAPH],
  data: {
    feedback_focus: "both",
    tags: ["reeds"],
    fields: { feedback_requested: "Is the frost too bright?" },
  },
};

// Each form with a draft that is ready to be submitted.
const FORMS = {
  help: {
    submission_type: "help",
    data: { fields: { description: "The page is frozen." } },
  },
  introduction: {
    submission_type: "introduction",
    data: { fields: { about: "I photograph frost." } },
  },
  new_member_image: {
    submission_type: "new_member_image",
    images: [PHOTOGRAPH],
  },
  project: {
    submission_type: "project",
    representative_image: PHOTOGRAPH,
    data: {
      method: "url",
      link_url: "https://example.com/reeds",
      feedback_types: ["cohesion"],
      tags: ["reeds"],
      fields: {
        project_description: "A winter of reeds.",
        creative_direction: "Quiet.",
        feedback_requested: "Does it hold together?",
        project_intent: "book",
      },
    },
  },
  "image&form=classic": IMAGE,
  "image&form=new": IMAGE,
};

acceptance("NPN Submissions | Submit form | lost answers", function (needs) {
  // `forum.lost` is what goes wrong with the next submission: "after" the post
  // is made or "before" it, a status, or something to answer with. While
  // `forum.offline`, nothing that is sent gets through.
  const forum = {};

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
  });

  needs.pretender((server, helper) => {
    const drop = (request) => {
      // What the browser does when the connection drops.
      Promise.resolve(forum.startingNew).then(() =>
        setTimeout(() => request.onerror(new Event("error")))
      );
      return new Promise(() => {});
    };
    const save = (id, request) => {
      if (forum.offline) {
        return drop(request);
      }
      const words = JSON.parse(request.requestBody);
      if (forum.posts.some((p) => p.form_key === words.form_key)) {
        return helper.response(404, { errors: ["Not found"] });
      }
      forum.drafts = [
        { ...forum.drafts.find((d) => d.id === id), ...words, id },
        ...forum.drafts.filter((d) => d.id !== id),
      ];
      return helper.response({ submission: forum.drafts[0] });
    };

    server.get("/npn-submissions/drafts", () =>
      helper.response({ drafts: forum.drafts })
    );
    server.post("/npn-submissions/drafts", (request) => save(2, request));
    server.put("/npn-submissions/drafts/:id", (request) =>
      save(parseInt(request.params.id, 10), request)
    );

    server.post("/npn-submissions/submissions", (request) => {
      forum.whileSubmitting?.();
      const words = JSON.parse(request.requestBody);
      if (forum.offline && forum.lost !== "after") {
        return drop(request);
      }
      const problem = forum.lost;
      forum.lost = null;
      if (problem === "before") {
        return drop(request);
      }
      if (problem === 422) {
        return helper.response(422, { errors: ["That title is too short."] });
      }
      if (forum.withdrawn.includes(words.attempt)) {
        return helper.response(409, {});
      }
      forum.posts.push(words);
      forum.drafts = forum.drafts.filter((d) => d.id !== words.draft_id);
      if (problem === "after") {
        return drop(request);
      }
      if (typeof problem === "number") {
        return helper.response(problem, {});
      }
      return (
        problem ?? helper.response({ submission: { topic_url: "/t/280" } })
      );
    });

    server.post("/npn-submissions/submissions/outcome", (request) => {
      forum.whileAsking?.();
      if (forum.offline) {
        return drop(request);
      }
      const known = JSON.parse(request.requestBody);
      forum.asked.push(known);
      forum.withdrawn.push(known.attempt);
      const post = forum.posts.find(
        (p) => p.form_key === known.form_key || p.draft_id === known.draft_id
      );
      return helper.response({
        submission: post
          ? { topic_url: "/t/280", data: { saved_by: post.form_key } }
          : null,
      });
    });

    server.post("/npn-submissions/preview", () =>
      helper.response({ cooked: "<p>The page is frozen.</p>", tags: [] })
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
  });

  needs.hooks.beforeEach(() => {
    forum.whileSubmitting = null;
    forum.whileAsking = null;
    forum.startingNew = null;
    forum.lost = null;
    forum.offline = false;
    forum.posts = [];
    forum.withdrawn = [];
    forum.asked = [];
  });

  async function openForm(name) {
    forum.drafts = [{ id: 1, title: "Frost on the reeds", ...FORMS[name] }];
    await visit(`/submit?type=${name}`);
    await click(".npn-image-form__draft-load");
  }

  async function dismiss(assert, words) {
    await waitFor(DIALOG);
    assert.dom(DIALOG).includesText(words);
    await click(CLOSE_DIALOG);
  }

  function atThePost(assert) {
    assert.true(currentURL().startsWith("/t/"), "at the post");
    assert.dom(DIALOG).doesNotExist();
    assert.strictEqual(forum.posts.length, 1, "posted once");
  }

  for (const name of Object.keys(FORMS)) {
    test(`${name}: takes the member to the post`, async function (assert) {
      await openForm(name);
      forum.lost = "after";
      await click(SUBMIT);
      atThePost(assert);
      assert.deepEqual(
        [
          forum.asked[0].draft_id,
          forum.asked[0].form_key,
          forum.asked[0].user_id,
        ],
        [1, forum.posts[0].form_key, 19]
      );
      assert.strictEqual(forum.asked[0].attempt, forum.posts[0].attempt);
      assert.deepEqual(forum.drafts, [], "and leaves no draft");
    });

    test(`${name}: says when it wasn't posted`, async function (assert) {
      await openForm(name);
      forum.lost = "before";
      await click(SUBMIT);
      await dismiss(assert, "This hasn’t been posted.");
      assert.dom(NOTE).doesNotExist();
      assert.dom(SUBMIT).isEnabled();
      assert
        .dom(".npn-image-form input[type='text']")
        .hasValue("Frost on the reeds");

      await click(SUBMIT);
      atThePost(assert);
      assert.notStrictEqual(forum.posts[0].attempt, forum.asked[0].attempt);
    });

    test(`${name}: looks again when the connection is back`, async function (assert) {
      await openForm(name);
      forum.lost = "after";
      forum.offline = true;
      await click(SUBMIT);
      await dismiss(assert, "we don’t know yet whether this was posted");
      assert.dom(NOTE).includesText("Please keep this page open.");
      assert.true(currentURL().startsWith("/submit"));

      forum.offline = false;
      await triggerEvent(window, "online");
      atThePost(assert);
    });
  }

  for (const [what, problem] of [
    ["an error from the server", 500],
    ["an error from something in between", 504],
    ["an answer that isn't the forum's", [200, {}, "<p>Welcome</p>"]],
    ["half an answer", [200, { "Content-Type": "application/json" }, '{"sub']],
    ["an empty answer", [200, { "Content-Type": "application/json" }, ""]],
  ]) {
    test(`${what} isn't believed`, async function (assert) {
      await openForm("help");
      forum.lost = problem;
      await click(SUBMIT);
      atThePost(assert);
    });
  }

  test("a refusal is still shown as it was", async function (assert) {
    await openForm("help");
    forum.lost = 422;
    await click(SUBMIT);
    await dismiss(assert, "That title is too short.");
    assert.deepEqual(forum.asked, []);
    assert.dom(NOTE).doesNotExist();
  });

  test("a press looks again, and posts once it's known that nothing was", async function (assert) {
    await openForm("help");
    forum.lost = "before";
    forum.offline = true;
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    assert.dom(NOTE).exists();
    assert.deepEqual(forum.posts, []);

    forum.offline = false;
    forum.lost = null;
    await click(SUBMIT);
    atThePost(assert);
    assert.strictEqual(forum.asked.length, 1);
  });

  test("a press finds the post", async function (assert) {
    await openForm("help");
    forum.lost = "after";
    forum.offline = true;
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    forum.offline = false;
    await click(SUBMIT);
    atThePost(assert);
  });

  test("says when the connection is back that nothing was posted", async function (assert) {
    await openForm("help");
    forum.lost = "before";
    forum.offline = true;
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    forum.offline = false;
    await triggerEvent(window, "online");
    await dismiss(assert, "This hasn’t been posted.");
    assert.dom(NOTE).doesNotExist();
    assert.dom("#npn-title").hasValue("Frost on the reeds");
  });

  test("closes what it said before it leaves", async function (assert) {
    await openForm("help");
    forum.lost = "after";
    forum.offline = true;
    await click(SUBMIT);
    await waitFor(DIALOG);
    forum.offline = false;
    await triggerEvent(window, "online");
    atThePost(assert);
  });

  test("from the preview", async function (assert) {
    await openForm("help");
    await click(PREVIEW);
    forum.lost = "after";
    await click(".d-modal .btn-primary");
    atThePost(assert);
    assert.dom(".d-modal").doesNotExist();
  });

  test("keeps the words that aren't in the post", async function (assert) {
    await openForm("help");
    forum.lost = "after";
    forum.offline = true;
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    await fillIn("#npn-title", "Frost on the reeds at dawn");

    forum.offline = false;
    await triggerEvent(window, "online");
    assert.true(currentURL().startsWith("/t/"));
    await dismiss(assert, "without what you changed afterwards");
    assert.strictEqual(forum.posts.length, 1);
    assert.deepEqual(
      forum.drafts.map((d) => [d.id, d.title]),
      [[2, "Frost on the reeds at dawn"]]
    );
  });

  test("keeps the words when another device posted the draft", async function (assert) {
    await openForm("help");
    forum.posts = [{ draft_id: 1, form_key: "another" }];
    forum.lost = "before";
    await click(SUBMIT);
    assert.true(currentURL().startsWith("/t/"));
    await dismiss(assert, "already posted from another tab or device");
    assert.strictEqual(forum.posts.length, 1);
    assert.true(forum.drafts.some((d) => d.id === 2));
  });

  test("leaves a member alone who went elsewhere", async function (assert) {
    await openForm("help");
    forum.lost = "after";
    forum.offline = true;
    await click(SUBMIT);
    await dismiss(assert, "we don’t know yet");
    forum.offline = false;
    await visit("/submit?type=introduction");
    await triggerEvent(window, "online");
    assert.true(currentURL().includes("introduction"));
    assert.deepEqual(forum.asked, []);
  });

  for (const [when, moment] of [
    ["Submit is on its way", "whileSubmitting"],
    ["the form asks", "whileAsking"],
  ]) {
    test(`says nothing over a new one begun while ${when}`, async function (assert) {
      await openForm("help");
      forum.lost = "before";
      forum[moment] = () => {
        forum[moment] = null;
        forum.offline = true;
        document.querySelector(".npn-image-form__start-new-button").click();
        // The button acts a moment later, and only then is the answer lost.
        forum.startingNew = waitUntil(
          () => !document.querySelector("#npn-title").value
        );
      };
      await click(SUBMIT);
      assert.dom("#npn-title").hasNoValue();
      assert.dom(DIALOG).doesNotExist();
      assert.dom(NOTE).doesNotExist();

      forum.offline = false;
      await triggerEvent(window, "online");
      assert.dom(DIALOG).doesNotExist();
      assert.dom(SUBMIT).isEnabled();
      assert.deepEqual(forum.asked, []);
    });
  }
});
