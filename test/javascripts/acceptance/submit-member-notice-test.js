import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const HUB_URL = "https://www.naturephotographers.network/auth/sign-in/";

// A signed-in free account, lapsed member or Nature Vision-only subscriber who
// taps "Create Post" lands on /submit without posting rights. The forum can't
// tell which of the three they are, so they get one button to the Member Hub,
// which shows each account its own next step.
acceptance(
  "NPN Submissions | Submit | signed in, no membership",
  function (needs) {
    needs.user({ can_npn_submit: false, npn_submit_needs_membership: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_member_hub_url: HUB_URL,
    });

    test("points to the Member Hub", async function (assert) {
      await visit("/submit?type=image");

      assert.dom(".npn-member-notice").exists("the member notice shows");
      assert
        .dom(".npn-member-notice__hub")
        .hasAttribute("href", HUB_URL, "the button goes to the Member Hub");
      assert
        .dom(".npn-guest-notice__trial")
        .doesNotExist("no trial button: a lapsed member is offered renewal");
      assert
        .dom(".npn-guest-notice__sign-in")
        .doesNotExist("no Sign in button for someone already signed in");
      assert.dom(".alert-error").doesNotExist("no bare permission error");
    });
  }
);

acceptance(
  "NPN Submissions | Submit | signed in, no membership, no hub address",
  function (needs) {
    needs.user({ can_npn_submit: false, npn_submit_needs_membership: true });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_member_hub_url: "",
    });

    test("falls back to the permission line", async function (assert) {
      await visit("/submit?type=image");

      assert
        .dom(".npn-member-notice")
        .doesNotExist("no notice without an address");
      assert.dom(".alert-error").exists("the permission line shows");
    });
  }
);

// Silenced accounts can't post for another reason, which the Member Hub
// can't fix, so they keep the plain line.
acceptance(
  "NPN Submissions | Submit | signed in, can't post for another reason",
  function (needs) {
    needs.user({ can_npn_submit: false, npn_submit_needs_membership: false });
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_member_hub_url: HUB_URL,
    });

    test("shows the permission line", async function (assert) {
      await visit("/submit?type=image");

      assert.dom(".npn-member-notice").doesNotExist("no Member Hub notice");
      assert.dom(".alert-error").exists("the permission line shows");
    });
  }
);
