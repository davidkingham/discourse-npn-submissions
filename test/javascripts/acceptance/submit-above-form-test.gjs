import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { withPluginApi } from "discourse/lib/plugin-api";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const NOTE = ".npn-submissions .made-up-note";

// The place above the form where a sibling plugin can speak.
acceptance("NPN Submissions | Submit form | above the form", function (needs) {
  needs.user({ can_npn_submit: true });
  needs.settings({ npn_submissions_enabled: true });
  needs.pretender((server, helper) => {
    server.get("/npn-submissions/drafts", () =>
      helper.response({ drafts: [] })
    );
    server.get("/npn-submissions/submissions/:id/edit", () =>
      helper.response({
        submission: {
          id: 1,
          submission_type: "help",
          title: "Frost on the reeds",
          data: { fields: { description: "The page is frozen." } },
        },
      })
    );
  });
  needs.hooks.beforeEach(() => {
    withPluginApi((api) => {
      api.renderInOutlet(
        "npn-submit-above-form",
        <template>
          <p class="made-up-note">{{@outletArgs.submissionType}}</p>
        </template>
      );
    });
  });

  test("a note shows on a new submission", async function (assert) {
    await visit("/submit?type=help");
    assert.dom("#npn-title").hasNoValue();
    assert.dom(NOTE).hasText("help");
  });

  test("a note doesn't show when a published post is edited", async function (assert) {
    await visit("/submit?edit=1");
    assert.dom("#npn-title").hasValue("Frost on the reeds");
    assert.dom(NOTE).doesNotExist();
  });
});
