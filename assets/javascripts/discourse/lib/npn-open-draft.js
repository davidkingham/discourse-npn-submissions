import { trustHTML } from "@ember/template";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { escapeExpression } from "discourse/lib/utilities";
import { i18n } from "discourse-i18n";
import { fetchDrafts, readDrafts } from "./npn-draft-requests";

// What the submission forms share about the member's saved drafts. `form` needs
// autosaver, dialog, modal, draftId, hydrate() and loadDrafts(). Each resolves to
// false, with the reason shown, when the form stays as it was.

// For a draft picked from the list. The list can be older than what another tab
// has saved since, so this asks the server for the draft as it is now.
export async function openDraft(form, { id }) {
  try {
    return await readDrafts((drafts) => {
      if (!drafts) {
        return false; // Signed out, and core says so.
      }
      const draft = drafts.find((d) => d.id === id);
      if (draft) {
        return showDraft(form, draft);
      }
      form.dialog.alert(i18n("npn_submissions.form.drafts.gone"));
      form.loadDrafts();
      return false;
    });
  } catch (e) {
    popupAjaxError(e);
    return false;
  }
}

// Whatever is in the form now stays a draft of its own, with its last words.
export async function showDraft(form, draft) {
  if (!(await settleDraft(form))) {
    return false;
  }
  if (!form.isDestroying) {
    form.modal.close(); // The preview of what was in the form until now.
    sayWhatIsMissing(form, draft);
  }
  form.draftId = draft.id;
  form.autosaver.opened(draft);
  form.hydrate(draft);
  form.loadDrafts();
  return true;
}

// Discourse deleted files of waiting drafts until this plugin told it not to.
// Without a word the member would post without them. There is one dialog, so
// this also says again what settleDraft() has just said in it.
function sayWhatIsMissing(form, { missing_files }) {
  if (!missing_files) {
    return;
  }
  const { count, notes } = missing_files;
  const lines = [i18n("npn_submissions.form.drafts.files_gone", { count })];
  if (form.autosaver.keptBoth) {
    lines.unshift(i18n("npn_submissions.form.drafts.kept_both"));
  }
  if (notes.length) {
    // The form can't show a note without its photograph.
    lines.push(
      i18n("npn_submissions.form.drafts.notes_of_gone", {
        count: notes.length,
      }),
      ...notes
    );
  }
  // A plain string would be shown as written, so mark the line breaks as HTML.
  form.dialog.alert({
    message: trustHTML(lines.map(escapeExpression).join("<br><br>")),
  });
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
    const drafts = await fetchDrafts();
    return drafts.some((draft) => draft.id === id);
  } catch {
    return true;
  }
}
