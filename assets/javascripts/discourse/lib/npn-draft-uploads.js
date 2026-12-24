import { trackedArray } from "@ember/reactive/collections";
import { ajax } from "discourse/lib/ajax";
import { refuseUnsupportedColourProfile } from "./npn-colour-profile";
import {
  DRAFTS_TIMEOUT_MS,
  DRAFTS_URL,
  fetchDrafts,
  saveBetween,
} from "./npn-draft-requests";
import {
  popupUploadError,
  refuseOversizedUpload,
  withSentSize,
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

// Every form on the page, and every batch of files on its way.
const forms = new Set();
const batches = trackedArray();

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

  // Uploads the files one after another. Resolves to how many had no room or
  // were there already, for the form to say so, or to nothing when it shows
  // another draft by then.
  async add(name, files) {
    const { form } = this;
    const place = this.places[name];
    const batch = {
      name,
      draft: form.autosaver.draft,
      draftKey: place.draftKey,
      room: place.max() - place.entries().length,
      noRoom: 0,
      duplicates: 0,
      // Everything it takes to put a file in the draft without the form.
      user: form.autosaver.draftParams.user_id,
      words: form.buildPayload(),
      editsPost: form.editing,
      services: { dialog: form.dialog, siteSettings: form.siteSettings },
    };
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
    return this.isShowing(batch.draft) ? batch : null;
  }

  async addOne(batch, file) {
    const shownBy = formShowing(batch.draft);
    if (!(shownBy ? shownBy.hasRoom(batch) : batch.room > 0)) {
      // Over the cap: count the rest rather than dropping them silently.
      batch.noRoom += 1;
      return;
    }
    if (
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
      popupUploadError(e, file, batch.services);
    }
  }

  isShowing(draft) {
    return forms.has(this) && this.shows(draft);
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

async function sendFile(file) {
  const formData = new FormData();
  formData.append("upload_type", "composer");
  formData.append("file", file);
  const upload = await ajax("/uploads.json", {
    type: "POST",
    data: formData,
    processData: false,
    contentType: false,
    ignoreUnsent: false,
  });
  return withSentSize(upload, file);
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
        data: withUpload(words.data ?? {}, batch.draftKey, upload),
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

function withUpload(data, draftKey, upload) {
  if (draftKey.endsWith("_upload_id")) {
    return { ...data, [draftKey]: data[draftKey] ?? upload.id };
  }
  const entries = data[draftKey] ?? [];
  return entries.some((entry) => entry.upload_id === upload.id)
    ? data
    : { ...data, [draftKey]: [...entries, { upload_id: upload.id, note: "" }] };
}
