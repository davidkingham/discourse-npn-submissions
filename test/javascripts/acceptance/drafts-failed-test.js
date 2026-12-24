import { click, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import DraftServer from "../helpers/draft-server";
import { FORMS } from "../helpers/ready-drafts";

const NOTE = ".npn-drafts-failed";
const RETRY = `${NOTE} .btn`;
const PICK_DRAFT = ".npn-image-form__draft-load";
const TITLE = "#npn-title, #npn-project-title";

acceptance(
  "NPN Submissions | Drafts that couldn't be loaded",
  function (needs) {
    const server = new DraftServer();

    needs.user({ can_npn_submit: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_new_image_form_enabled: true,
      npn_submissions_ai_tag_suggestions_enabled: false,
    });
    needs.pretender((pretender, helper) => server.serve(pretender, helper));
    needs.hooks.beforeEach(() => server.reset());

    for (const [type, draft] of Object.entries(FORMS)) {
      test(`${type}: says so, and tries again`, async function (assert) {
        const { id } = server.add({ ...draft, title: "Frost on the reeds" });
        server.online = false;
        await visit(`/submit?type=${type}`);
        assert
          .dom(`${NOTE} [role='alert']`)
          .hasText(
            "We couldn’t load your saved drafts. Check your internet connection, then try again."
          );
        assert.dom(PICK_DRAFT).doesNotExist();

        await click(RETRY);
        assert.dom(NOTE).exists("still no connection");

        server.online = true;
        await click(RETRY);
        assert.dom(NOTE).doesNotExist();
        await click(PICK_DRAFT);
        if (type !== "project") {
          assert.dom(TITLE).hasValue("Frost on the reeds");
        }
        assert.dom(NOTE).doesNotExist();
        assert.strictEqual(server.find(id).title, "Frost on the reeds");
      });
    }

    test("a draft that the address asks for opens once it's there", async function (assert) {
      const { id } = server.add({
        ...FORMS["image&form=classic"],
        title: "Frost on the reeds",
      });
      server.online = false;
      await visit(`/submit?type=image&form=classic&draft=${id}`);
      assert.dom(TITLE).hasValue("");

      server.online = true;
      await click(RETRY);
      assert.dom(TITLE).hasValue("Frost on the reeds");
      assert.dom(NOTE).doesNotExist();
    });

    test("the list stays when it can't be loaded again", async function (assert) {
      server.add({ ...FORMS.introduction, title: "Frost on the reeds" });
      server.add({ ...FORMS.introduction, title: "Heron at dawn" });
      await visit("/submit?type=introduction");
      await click(PICK_DRAFT);
      assert.dom(PICK_DRAFT).exists({ count: 1 });

      server.online = false;
      await click(".npn-image-form__start-new-button");
      assert.dom(NOTE).exists();
      assert.dom(PICK_DRAFT).exists({ count: 2 });
    });
  }
);
