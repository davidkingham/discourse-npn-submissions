import { visit } from "@ember/test-helpers";
import { test } from "qunit";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const TRIAL_URL =
  "https://members.naturephotographers.network/checkout?plan=80322";
const CONTACT_URL = "https://www.naturephotographers.network/contact/";

// A visitor who isn't signed in and taps "Create Post" lands on /submit. They
// need a way forward: Sign in, or start the trial.
acceptance("NPN Submissions | Submit | signed out", function (needs) {
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_trial_url: TRIAL_URL,
    npn_submissions_contact_url: CONTACT_URL,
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
    assert
      .dom(".npn-guest-notice__contact")
      .doesNotExist("the contact form is only offered for help");
  });

  test("offers the contact form to someone who needs help", async function (assert) {
    await visit("/submit?type=help");

    assert
      .dom(".npn-guest-notice__sign-in")
      .exists("there is a Sign in button");
    assert
      .dom(".npn-guest-notice__contact")
      .hasAttribute("href", CONTACT_URL, "the other button goes to the form");
    assert
      .dom(".npn-guest-notice__trial")
      .doesNotExist("no trial for someone who asked for help");
    assert.dom(".npn-help-form").doesNotExist("the form stays closed");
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
