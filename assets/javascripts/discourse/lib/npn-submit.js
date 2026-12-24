import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";
import { holdDraft } from "./npn-open-draft";

// Sending a submission, the same way from every form. `form` needs autosaver,
// uploads, dialog, modal, router, draftId, submitting, buildPayload() and
// loadDrafts().
//
// On a weak connection the server can make the post and its answer still get
// lost. The form never guesses then. It asks the server what became of the
// submission, and as long as that can't be answered either, it says so and goes
// on asking.

const SUBMISSIONS_URL = "/npn-submissions/submissions";
// After this long an answer counts as lost. A phone can wait for one on a dead
// connection for minutes.
const SUBMIT_TIMEOUT_MS = 30000;
const OUTCOME_TIMEOUT_MS = 15000;
const ASK_AGAIN_MS = 10000;

// Resolves to true when the submission is posted and the member is on their way
// to it. `prepare` runs before the form is read.
export async function submitForm(form, prepare) {
  const { autosaver } = form;
  form.submitting = true;
  try {
    // Pressed again before it's known what became of the last one. When that
    // turns out not to be posted, this press posts.
    if (autosaver.unanswered) {
      const posted = await findOut(form);
      if (posted === null && autosaver.unanswered) {
        say(form, "unknown");
      }
      if (posted !== false) {
        return !!posted;
      }
    }

    const { form_key } = autosaver.draftParams;
    await prepare?.();
    if (!(await holdDraft(form))) {
      return false;
    }
    // The member can open another draft meanwhile, or start a new one. They
    // didn't press Submit for that.
    if (autosaver.draftParams.form_key !== form_key) {
      return false;
    }
    return await send(form);
  } catch (e) {
    popupAjaxError(e);
    return false;
  } finally {
    autosaver.release();
    // Once it's posted there is nothing left to submit.
    form.submitting = autosaver.isStopped;
  }
}

async function send(form) {
  const { autosaver } = form;
  const words = form.buildPayload();
  const known = { ...autosaver.draftParams, attempt: crypto.randomUUID() };
  let submission;
  try {
    const result = await post(
      SUBMISSIONS_URL,
      { ...words, ...known },
      SUBMIT_TIMEOUT_MS
    );
    if (result === undefined) {
      return false; // Signed out, and core says so.
    }
    submission = result.submission;
  } catch (e) {
    if (isRefusal(e)) {
      throw e;
    }
  }

  if (autosaver.draftParams.form_key !== known.form_key) {
    return false; // The form shows something else by now.
  }
  if (submission?.topic_url) {
    goToPost(form, submission);
    return true;
  }
  if (form.isDestroying) {
    return false; // The member has left, and shouldn't be called back.
  }
  autosaver.unanswered = { known, words: JSON.stringify(words) };
  const posted = await findOut(form);
  if (posted === false) {
    say(form, "not_posted");
  } else if (posted === null && autosaver.unanswered) {
    say(form, "unknown");
    keepAsking(form);
  }
  return !!posted;
}

// The server read the submission and turned it down. Anything else, like an
// error from the server or something in between, can come after the post is made.
function isRefusal(error) {
  const status = error.jqXHR?.status;
  return status >= 400 && status < 500;
}

// What became of the unanswered submission. Resolves to true when it was posted,
// and takes the member there; to false when it wasn't, and never will be (see
// Submitter.outcome); to null when that can't be told yet.
function findOut(form) {
  const sent = form.autosaver.unanswered;
  // One at a time: a press can come while the form asks by itself.
  sent.asking ??= ask(form, sent).finally(() => (sent.asking = null));
  return sent.asking;
}

async function ask(form, sent) {
  const { autosaver } = form;
  let submission;
  try {
    const url = `${SUBMISSIONS_URL}/outcome`;
    ({ submission } = await post(url, sent.known, OUTCOME_TIMEOUT_MS));
  } catch {
    return null;
  }
  // The form has gone, or shows something else by now. Or there is an answer,
  // but not one from the forum.
  if (autosaver.unanswered !== sent || submission === undefined) {
    return null;
  }
  if (!submission) {
    autosaver.unanswered = null;
    return false;
  }

  // The form can hold more than was posted: the member wrote on after Submit or
  // chose another file, or their draft was posted from another device.
  const byThisForm = submission.data?.saved_by === sent.known.form_key;
  if (
    byThisForm &&
    !form.uploads.any &&
    JSON.stringify(form.buildPayload()) === sent.words
  ) {
    goToPost(form, submission);
    return true;
  }
  if (!(await keepAsDraft(form, sent))) {
    return null;
  }
  goToPost(form, submission);
  if (form.draftId) {
    say(form, byThisForm ? "changes_kept" : "posted_elsewhere");
  }
  return true;
}

// Keeps what is in the form as a draft of its own. Resolves to false when it
// couldn't be saved; the next round tries the same draft again.
async function keepAsDraft(form, sent) {
  const { autosaver } = form;
  if (autosaver.draftParams.form_key === sent.known.form_key) {
    form.draftId = null;
    autosaver.startOver();
    autosaver.unanswered = sent;
  }
  // Held for the submission, it wouldn't make a new draft.
  autosaver.release();
  autosaver.schedule();
  await autosaver.hold();
  if (autosaver.hasPendingChanges || autosaver.unanswered !== sent) {
    autosaver.release();
    return false;
  }
  return true;
}

function goToPost(form, submission) {
  const { autosaver, dialog, modal, router } = form;
  if (autosaver.unanswered) {
    // What the form said meanwhile, and the preview it may have been sent from.
    dialog.cancel();
    modal.close();
  }
  autosaver.stop();
  router.transitionTo(submission.topic_url);
}

// Until it's known what became of the submission, or the form is gone or shows
// something else. A weak connection doesn't always count as "offline", so the
// browser's word that it is back isn't enough.
function keepAsking(form) {
  const { autosaver } = form;
  const sent = autosaver.unanswered;
  const askAgain = async () => {
    if (autosaver.unanswered === sent && !form.submitting) {
      const posted = await findOut(form);
      if (posted) {
        form.submitting = true;
      } else if (posted === false && !form.submitting) {
        say(form, "not_posted");
        autosaver.schedule();
      }
    }
    if (autosaver.unanswered !== sent) {
      clearInterval(timer);
      window.removeEventListener("online", askAgain);
    }
  };
  const timer = setInterval(askAgain, ASK_AGAIN_MS);
  window.addEventListener("online", askAgain);
}

function say(form, key) {
  form.dialog.alert(i18n(`npn_submissions.form.submission.${key}`));
}

function post(url, data, timeout) {
  return ajax(url, {
    type: "POST",
    contentType: "application/json",
    data: JSON.stringify(data),
    // See isConnectionError() in npn-upload-size.js.
    ignoreUnsent: false,
    timeout,
  });
}
