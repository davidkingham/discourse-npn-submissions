import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

// Opening one of the member's saved drafts, shared by the submission forms.
// `form` needs autosaver, dialog, draftId, hydrate() and loadDrafts(). Both
// resolve to false, with the reason shown, when the form stays as it was.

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
  if (!(await form.autosaver.settle())) {
    return false;
  }
  form.draftId = draft.id;
  form.hydrate(draft);
  form.loadDrafts();
  return true;
}
