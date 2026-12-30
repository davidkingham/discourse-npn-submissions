import { trackedArray } from "@ember/reactive/collections";
import { trustHTML } from "@ember/template";
import { ajax } from "discourse/lib/ajax";
import { escapeExpression } from "discourse/lib/utilities";
import { i18n } from "discourse-i18n";
import { refuseUnsupportedColourProfile } from "./npn-colour-profile";
import {
  DRAFTS_TIMEOUT_MS,
  DRAFTS_URL,
  fetchDrafts,
  saveBetween,
} from "./npn-draft-requests";
import { refuseUnshownKind } from "./npn-photo-kind";
import { sendFile, wentSilent } from "./npn-send-file";
import {
  isConnectionError,
  popupUploadError,
  refuseOversizedUpload,
} from "./npn-upload-size";

// The files that the submission forms upload into their drafts.
//
// On a weak connection an upload can take minutes, and the member goes on
// working. They write notes, remove a photograph, open another draft, switch
// to the other image form, or leave. So an upload belongs to the draft that it
// was chosen for, and joins that draft as it is once the upload is done:
//   - in the form that shows the draft by then, whichever that is;
//   - behind the scenes when no form shows it. When it was never saved, because
//     the photograph was the first thing in it, it becomes a draft now;
//   - nowhere when the draft was discarded or posted meanwhile.
// The same goes for a file that is sent again because the connection dropped.

// Every form on the page, and every batch of files on its way.
const forms = new Set();
const batches = trackedArray();
// The batches in the message about files that were lost. See offerAgain().
let asking = { batches: [] };

// An upload can't outlive the page.
function askFirst(event) {
  event.preventDefault();
}

// `form` needs autosaver, dialog, siteSettings, editing, buildPayload() and
// loadDrafts(). `places` says where the form keeps its uploads, by name:
//   entries   - () => [{ upload, note }], as they are now
//   change    - (nextEntries) => void
//   max       - () => number
//   draftKey  - where the draft keeps them in its `data`: a list of
//               { upload_id, note }, or a single id in a key that says so
//   takenIds  - () => ids of uploads that may not be added here too (optional)
//   anyKind   - true when it doesn't take photographs, so any kind of file will
//               do (optional)
//   added     - (upload, file) => void, for each one added to the form
//               (optional)
export default class NpnDraftUploads {
  constructor(form, places, { checkColourProfile = true } = {}) {
    this.form = form;
    this.places = places;
    this.checkColourProfile = checkColourProfile;
    forms.add(this);
  }

  teardown() {
    forms.delete(this);
  }

  // Something is on its way to the draft that the form shows now.
  get any() {
    return batches.some((batch) => this.shows(batch.draft));
  }

  // The same, for one of the form's places.
  isBusy(name) {
    return batches.some(
      (batch) => batch.name === name && this.shows(batch.draft)
    );
  }

  shows(draft) {
    const shown = this.form.autosaver.draft;
    return shown === draft || (!!draft.id && shown.id === draft.id);
  }

  // Uploads the files one after another. `leftOut` hears how many had no room or
  // were there already, for the form to say so, unless it shows another draft by
  // then. It hears again when the member sends the lost ones again.
  add(name, files, leftOut) {
    const { form } = this;
    const place = this.places[name];
    const batch = {
      name,
      leftOut,
      draft: form.autosaver.draft,
      draftKey: place.draftKey,
      room: place.max() - place.entries().length,
      // Everything it takes to put a file in the draft without the form.
      user: form.autosaver.draftParams.user_id,
      words: form.buildPayload(),
      editsPost: form.editing,
      services: { dialog: form.dialog, siteSettings: form.siteSettings },
    };
    return this.send(batch, files);
  }

  async send(batch, files) {
    Object.assign(batch, { noRoom: 0, duplicates: 0, lost: [], silent: false });
    batches.push(batch);
    window.addEventListener("beforeunload", askFirst);
    try {
      for (const file of files) {
        await this.addOne(batch, file);
      }
    } finally {
      batches.splice(batches.indexOf(batch), 1);
      if (!batches.length) {
        window.removeEventListener("beforeunload", askFirst);
      }
    }
    if (forms.has(this) && this.shows(batch.draft)) {
      batch.leftOut?.(batch);
    }
    if (batch.lost.length) {
      this.offerAgain(batch);
    }
  }

  // Uploads for two drafts can be lost at once. A second message takes the place
  // of the first, so it names the files of both, and "Try again" sends them all.
  offerAgain(batch) {
    const { dialog } = batch.services;
    const stillAsking = asking.message && dialog.message === asking.message;
    const lost = [
      ...(stillAsking ? asking.batches : []),
      { uploads: this, batch, files: batch.lost },
    ];
    const files = lost.flatMap((each) => each.files);
    // Older versions of Discourse show a plain string as HTML, newer ones as
    // written. Escaped and marked as HTML, the names read the same in both.
    const message = trustHTML(
      i18n("npn_submissions.form.upload_lost", {
        count: files.length,
        names: files
          .map(({ name }) => `“${escapeExpression(name)}”`)
          .join(", "),
      })
    );
    asking = { message, batches: lost };
    dialog.confirm({
      message,
      confirmButtonLabel: "npn_submissions.form.try_again",
      didConfirm: () => {
        lost.forEach((each) => each.uploads.send(each.batch, each.files));
      },
    });
  }

  async addOne(batch, file) {
    if (batch.silent) {
      // Each of them would take as long to give up.
      batch.lost.push(file);
      return;
    }
    const shownBy = formShowing(batch.draft);
    if (!(shownBy ? shownBy.hasRoom(batch) : batch.room > 0)) {
      // Over the cap: count the rest rather than dropping them silently.
      batch.noRoom += 1;
      return;
    }
    if (
      (!this.places[batch.name].anyKind &&
        (await refuseUnshownKind(file, batch.services))) ||
      refuseOversizedUpload(file, batch.services) ||
      (this.checkColourProfile &&
        (await refuseUnsupportedColourProfile(file, batch.services)))
    ) {
      return;
    }
    try {
      const upload = await sendFile(file);
      if (upload) {
        await putInItsDraft(batch, upload, file);
      }
    } catch (e) {
      if (isConnectionError(e)) {
        batch.lost.push(file);
        batch.silent = wentSilent(e);
      } else {
        popupUploadError(e, file, batch.services);
      }
    }
  }

  hasRoom({ name }) {
    const place = this.places[name];
    return !!place && place.entries().length < place.max();
  }

  // Into the form as it is now.
  put(batch, upload, file) {
    const place = this.places[batch.name];
    const entries = place.entries();
    const taken = [
      ...entries.map((entry) => entry.upload.id),
      ...(place.takenIds?.() ?? []),
    ];
    // By id, because Discourse returns the same upload for an identical file.
    if (taken.includes(upload.id)) {
      batch.duplicates += 1;
    } else if (!this.hasRoom(batch)) {
      batch.noRoom += 1;
    } else {
      batch.room -= 1;
      place.change([...entries, { upload, note: "" }]);
      place.added?.(upload, file);
    }
  }
}

// A place for one file, which the form keeps in `property`.
export function placeForOne(form, property, draftKey) {
  return {
    draftKey,
    max: () => 1,
    entries: () => (form[property] ? [{ upload: form[property] }] : []),
    change: ([entry]) => {
      form[property] = entry.upload;
      form.scheduleAutosave();
    },
  };
}

function formShowing(draft) {
  return [...forms].find((uploads) => uploads.shows(draft));
}

async function putInItsDraft(batch, upload, file) {
  const shownBy = formShowing(batch.draft);
  if (shownBy) {
    shownBy.put(batch, upload, file);
  } else if (!batch.editsPost) {
    await saveBetween(async () => {
      // The draft may have been opened again while this waited.
      const openedBy = formShowing(batch.draft);
      if (openedBy) {
        openedBy.put(batch, upload, file);
      } else {
        await saveInItsDraft(batch, upload);
      }
    });
  }
}

// Behind the forms' backs. The server keeps both when the draft changes on
// another device meanwhile, so it gets all of the draft's words here.
async function saveInItsDraft(batch, upload) {
  const { draft, user } = batch;
  const drafts = await fetchDrafts();
  if (!drafts) {
    return; // Signed out, and core says so.
  }
  const saved = drafts.find(
    ({ id, data }) => id === draft.id || data?.saved_by === draft.key
  );
  if (!saved && draft.id) {
    return; // Discarded or posted.
  }
  const words = saved ?? batch.words;
  const { submission } = await ajax(
    saved ? `${DRAFTS_URL}/${saved.id}` : DRAFTS_URL,
    {
      type: saved ? "PUT" : "POST",
      contentType: "application/json",
      data: JSON.stringify({
        submission_type: words.submission_type,
        critique_style: words.critique_style,
        title: words.title,
        client_timezone: words.client_timezone,
        data: withUpload(words, batch.draftKey, upload),
        user_id: user,
        form_key: draft.key,
        seen_at: saved?.updated_at,
      }),
      ignoreUnsent: false,
      timeout: DRAFTS_TIMEOUT_MS,
    }
  );
  batch.room -= 1;
  draft.id = submission.id;
  if (!saved) {
    [...forms].forEach(({ form }) => !form.editing && form.loadDrafts());
  }
}

function withUpload(words, draftKey, upload) {
  const data = words.data ?? {};
  if (draftKey.endsWith("_upload_id")) {
    // The draft can still name a file that the forum no longer has. The server
    // sends the file itself, as `pdf` for "pdf_upload_id", only when it's there.
    const isThere = words[draftKey.replace("_upload_id", "")];
    return { ...data, [draftKey]: isThere ? data[draftKey] : upload.id };
  }
  const entries = data[draftKey] ?? [];
  return entries.some((entry) => entry.upload_id === upload.id)
    ? data
    : { ...data, [draftKey]: [...entries, { upload_id: upload.id, note: "" }] };
}
