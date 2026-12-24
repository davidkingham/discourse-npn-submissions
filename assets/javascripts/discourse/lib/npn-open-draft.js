import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

// What the submission forms share about the member's saved drafts. `form` needs
// autosaver, dialog, modal, draftId, hydrate() and loadDrafts(). Each resolves to
// false, with the reason shown, when the form stays as it was.

// For a draft picked from the list. The list can be older than what another tab
// has saved since, so this asks the server for the draft as it is now.
export async function openDraft(form, { id }) {
  let draft;
  try {
    await form.autosaver.savesSettled();
    const result = await ajax("/npn-submissions/drafts", {
      // See isConnectionError() in npn-upload-size.js.
      ignoreUnsent: false,
    });
    if (!result) {
      return false; // Signed out, and core says so.
    }
    draft = result.drafts.find((d) => d.id === id);
  } catch (e) {
    popupAjaxError(e);
    return false;
  }
  if (!draft) {
    form.dialog.alert(i18n("npn_submissions.form.drafts.gone"));
    form.loadDrafts();
    return false;
  }
  return showDraft(form, draft);
}

// Whatever is in the form now stays a draft of its own, with its last words.
export async function showDraft(form, draft) {
  if (!(await settleDraft(form))) {
    return false;
  }
  if (!form.isDestroying) {
    form.modal.close(); // The preview of what was in the form until now.
  }
  form.draftId = draft.id;
  form.autosaver.opened(draft);
  form.hydrate(draft);
  form.loadDrafts();
  return true;
}

// Before the form shows something else. See NpnDraftAutosaver.settle().
export async function settleDraft(form) {
  const settled = await form.autosaver.settle();
  if (form.autosaver.keptBoth) {
    form.dialog.alert(i18n("npn_submissions.form.drafts.kept_both"));
  }
  return settled;
}

// Before a submission is sent. When there is another version from another device,
// the member hears of it first, and the next Submit sends this one.
export async function holdDraft(form) {
  const other = await form.autosaver.hold();
  if (!other) {
    return true;
  }
  if (await isDraft(other)) {
    form.dialog.alert(i18n("npn_submissions.form.drafts.not_posted_yet"));
  } else {
    form.autosaver.keptBoth = false;
    form.dialog.alert(i18n("npn_submissions.form.drafts.other_gone"));
    form.loadDrafts();
  }
  return false;
}

// Taken to be one when the server can't be asked: the list still offers it.
async function isDraft(id) {
  try {
    const { drafts } = await ajax("/npn-submissions/drafts", {
      ignoreUnsent: false,
    });
    return drafts.some((draft) => draft.id === id);
  } catch {
    return true;
  }
}
