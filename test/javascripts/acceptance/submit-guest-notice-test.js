import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const TRIAL_URL =
  "https://members.naturephotographers.network/checkout?plan=80322";

// A visitor who isn't signed in and taps "Create Post" lands on /submit. They
// need a way forward: Sign in, or start the trial.
acceptance("NPN Submissions | Submit | signed out", function (needs) {
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_trial_url: TRIAL_URL,
  });

  test("offers Sign in and the 14-day trial", async function (assert) {
    await visit("/submit?type=image");

    assert.dom(".npn-guest-notice").exists("the guest notice shows");
    assert
      .dom(".npn-guest-notice__sign-in")
      .exists("there is a Sign in button");
    assert
      .dom(".npn-guest-notice__trial")
      .hasAttribute("href", TRIAL_URL, "the trial button goes to checkout");
  });
});

acceptance(
  "NPN Submissions | Submit | signed out, no trial address",
  function (needs) {
    needs.settings({
      npn_submissions_enabled: true,
      npn_submissions_trial_url: "",
    });

    test("shows only Sign in", async function (assert) {
      await visit("/submit?type=project");

      assert
        .dom(".npn-guest-notice__sign-in")
        .exists("there is a Sign in button");
      assert
        .dom(".npn-guest-notice__trial")
        .doesNotExist("no trial button without an address");
      assert
        .dom(".npn-guest-notice__body")
        .doesNotIncludeText("trial", "the text doesn't mention a trial");
    });
  }
);
