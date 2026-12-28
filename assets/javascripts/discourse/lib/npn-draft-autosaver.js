import { tracked } from "@glimmer/tracking";
import { isDestroying } from "@ember/destroyable";
import { action } from "@ember/object";
import { cancel, later } from "@ember/runloop";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { getOwnerWithFallback } from "discourse/lib/get-owner";
import getURL from "discourse/lib/get-url";
import Session from "discourse/models/session";
import User from "discourse/models/user";
import { i18n } from "discourse-i18n";
import {
  DRAFTS_TIMEOUT_MS,
  DRAFTS_URL,
  trackLastWords,
  trackSave,
} from "./npn-draft-requests";
import { isConnectionError } from "./npn-upload-size";

const DEBOUNCE_MS = 2500;
const TICK_MS = 60000;
// While the connection is down. A browser doesn't always notice that it is back.
const RETRY_MS = 10000;
// Browsers refuse to finish a larger request once the page has gone (64 KB for
// all of a page's requests together).
const KEEPALIVE_MAX_BYTES = 60000;
// A save that takes longer than this may not get through.
const SLOW_SAVE_MS = 3000;

// From one photo form to the other, see handOver().
let handedOver = null;

// The draft that a form shows, for work that can end when the form shows another
// one: an upload. A new object each time the form shows something else.
class ShownDraft {
  // Unknown until the draft is first saved.
  @tracked id;
  key = crypto.randomUUID();

  constructor(id) {
    this.id = id;
  }

  // The same words go on as a draft of their own.
  startOver() {
    this.key = crypto.randomUUID();
    this.id = undefined;
  }
}

// Shared autosave engine for the submission forms. Debounced, quiet, and uses a
// single draft record (creating one only once there is meaningful content, then
// updating it). Manual "Save Draft" goes through the same path (saveNow) so it
// never creates a duplicate.
//
// It also saves once more as the member leaves: by a link or Back within the
// forum (teardown), and by a reload, closing the tab, or switching to another
// tab or app (the page's own events; a phone may never bring that page back).
// Before a reload or a close the browser asks first when that save may not get
// through.
//
// When the connection drops, it saves again as soon as the connection is back,
// also when the member has left the form by then.
//
// The same draft can be open on another device or in another tab. The server
// tells by `form_key` and `seen_at` (see DraftStore.save) whether this form knows
// the draft's last words. When it doesn't, it keeps both: the form goes on with a
// second draft, and onKeptBoth is called.
//
// status: "idle" | "saving" | "saved" | "failed" | "empty"
// It is "empty" from a press of Save Draft with nothing to save until there is.
export default class NpnDraftAutosaver {
  @tracked status = "idle";
  @tracked lastSavedAt = null;
  // Advances each minute so the "saved N minutes ago" label refreshes while idle.
  // A save that failed is tried again then.
  @tracked tick = 0;
  // The form's words were kept beside another version of its draft. Until the
  // form shows another draft, or begins settle().
  @tracked keptBoth = false;
  // A submission of this form that never got an answer, while nobody knows what
  // became of it. See npn-submit.js.
  @tracked unanswered = null;
  // The save that a press of Save Draft asked for, until it is done, as a promise.
  // The ones that a form does by itself aren't here.
  @tracked savingNow = null;
  // See ShownDraft.
  @tracked draft;

  constructor({
    buildPayload,
    hasContent,
    getDraftId,
    setDraftId,
    onKeptBoth,
  }) {
    this._buildPayload = buildPayload;
    this._hasContent = hasContent;
    this._getDraftId = getDraftId;
    this._setDraftId = setDraftId;
    this._onKeptBoth = onKeptBoth;
    this._app = getOwnerWithFallback();
    this._debounce = null;
    this._tickTimer = null;
    this._retryTimer = null;
    // Set while the form is gone and this still tries to save its last words.
    this._lastWordsDone = null;
    this._stopped = false;
    this._tornDown = false;
    // Between hold() and release(): the form is being submitted.
    this._held = false;
    // The id of the other version, while the member hasn't been asked yet which
    // of the two to submit.
    this._other = null;
    // There are edits that no save has picked up yet.
    this._unsaved = false;
    // The save on its way, as a promise that never rejects, and when it began.
    this._saving = null;
    this._savingSince = 0;
    // Bumped by reset() so an in-flight save started for an abandoned draft can't
    // re-attach the freshly reset form to it.
    this._generation = 0;
    this.opened();
    this._listen();
  }

  get isSaving() {
    return this.status === "saving";
  }

  // True when there are edits that aren't safely persisted yet: some are waiting
  // for a save, or a save is in flight. Used to decide whether resetting the
  // form needs a confirmation.
  get hasPendingChanges() {
    return this._unsaved || !!this._saving;
  }

  get isStopped() {
    return this._stopped;
  }

  // Tells the server which draft this is, what this form knows of it, and whose
  // form it is: someone else may have signed in in this browser since.
  get draftParams() {
    return {
      user_id: User.current()?.id,
      draft_id: this._getDraftId(),
      form_key: this.draft.key,
      seen_at: this._seenAt,
    };
  }

  // Call when the form shows another draft, or none.
  opened(draft) {
    this.draft = new ShownDraft(draft?.id);
    this._forgetEmpty();
    this._known(draft);
  }

  // When the form goes on with the words it has, but the draft they were in is
  // gone.
  startOver() {
    this.draft.startOver();
    this._known();
  }

  _known(draft) {
    // What was last read aloud of a save that ended.
    this._said = null;
    this._seenAt = draft?.updated_at;
    this.keptBoth = false;
    this.unanswered = null;
    this._other = null;
    if (draft && handedOver) {
      if (handedOver.draftId === draft.id) {
        this.keptBoth = true;
        this._other = handedOver.other;
      }
      handedOver = null;
    }
  }

  // Before another form opens the same draft, so that it still asks.
  handOver() {
    handedOver = this._other && {
      draftId: this._getDraftId(),
      other: this._other,
    };
  }

  get minutesSinceSave() {
    // Reading `tick` (always >= 0) keeps this reactive to the minute timer.
    if (!this.lastSavedAt || this.tick < 0) {
      return 0;
    }
    return Math.floor((Date.now() - this.lastSavedAt) / 60000);
  }

  // Call on any meaningful change. Debounced; won't create an empty draft.
  schedule() {
    if (this._stopped || !this._shouldSave()) {
      return;
    }
    this._unsaved = true;
    this._forgetEmpty();
    this._cancelDebounce();
    if (!this._held) {
      this._debounce = later(() => this.save(), DEBOUNCE_MS);
    }
  }

  // Wait for a save that is on its way. Another one can start as it ends, hence
  // the loop.
  async savesDone() {
    while (this._saving) {
      await this._saving;
    }
  }

  // For work that takes a while, like a preview. Returns a function that tells
  // whether the form is still there, with the draft that it shows now: the member
  // can open another one meanwhile, start a new one, or leave.
  watch() {
    const formKey = this.draft.key;
    return () => !this._tornDown && this.draft.key === formKey;
  }

  // Manual Save Draft: save immediately, surfacing errors to the user. Pressed
  // again meanwhile, it is still the same save.
  saveNow() {
    this.savingNow ??= this._saveNow().finally(() => (this.savingNow = null));
    return this.savingNow;
  }

  async _saveNow() {
    this._cancelDebounce();
    await this.savesDone();
    const empty = !this._shouldSave();
    await this.save({ manual: true });
    if (empty) {
      this.status = "empty";
      this._say("empty");
    }
  }

  _forgetEmpty() {
    if (this.status === "empty") {
      this.status = "idle";
    }
  }

  // Before the form shows another draft: save what is in it now. Resolves to
  // false, with the error shown, when that isn't safely saved.
  async settle() {
    this.keptBoth = false;
    let saved;
    do {
      this._cancelDebounce();
      await this.savesDone();
      saved = !this._unsaved || (await this.save({ manual: true }));
      // Again if Submit or Save Draft was quicker to start a save, or the member
      // typed on meanwhile. A held save would never end that.
    } while (saved && (this._saving || (this._unsaved && !this._held)));
    return saved;
  }

  // Before a submission is sent: see that there is a draft for it to use up. The
  // server makes one of its own otherwise, and if it then refuses the
  // submission, that one and the form's next save are two. The form's own draft
  // may have been discarded in another tab, so it is saved again too. No new
  // draft is made until release(), which picks up again if the submission was
  // refused.
  //
  // Resolves to the id of the other version, once, when both versions of the
  // draft were kept, by this save or by one before it. The member may not have
  // seen the note, and should hear of the other one before this one is posted.
  async hold() {
    this._cancelDebounce();
    // Again if another save, like the one of Save Draft, was quicker to start.
    do {
      await this.savesDone();
      await this.save();
    } while (this._saving);
    this._held = true;
    this._cancelDebounce();
    const other = this._other;
    this._other = null;
    return other;
  }

  release() {
    this._held = false;
    if (!this._unsaved) {
      return;
    }
    if (this._tornDown) {
      this._flush();
    } else {
      this.schedule();
    }
  }

  // Resolves to false only when a save was tried and failed. `leaving` is for a
  // page on its way out: it won't wait for a save that is already on its way.
  async save({ manual = false, leaving = false } = {}) {
    if (this._stopped || !this._shouldSave()) {
      this._unsaved = false;
      // Nothing to try again for, and an upload may be waiting for that.
      this._keepRetrying(false);
      return true;
    }
    if (this._held && !this._getDraftId()) {
      return true;
    }
    if (this._saving && !leaving) {
      // A save is already running; reschedule so the latest edit isn't lost.
      this.schedule();
      return true;
    }

    this._cancelDebounce();
    const saving = trackSave(this._send({ manual, leaving }));
    if (!this._saving) {
      this._savingSince = Date.now();
    }
    this._saving = saving;
    const saved = await saving;
    if (this._saving === saving) {
      this._saving = null;
    }
    return saved;
  }

  async _send({ manual, leaving }) {
    const generation = this._generation;
    const { draft } = this;
    this._unsaved = false;
    // It stays "failed" until a save gets through, or the member would see every
    // try.
    const hadFailed = this.status === "failed";
    if (manual || !hadFailed) {
      this.status = "saving";
    }
    if (manual) {
      this._say("saving");
    }
    try {
      const { draft_id: draftId, ...known } = this.draftParams;
      const payload = { ...this._buildPayload(), ...known };
      const result = await sendDraft(draftId, payload, leaving);
      // A new id when the draft was discarded in another tab. Signed out there
      // is no submission at all, and this throws: nothing was saved.
      const { id, updated_at } = result.submission;
      if (draft.key === known.form_key) {
        draft.id = id;
      }
      // If the form was reset (Start New) while this save was in flight, don't
      // re-attach the now-blank form to the abandoned draft.
      if (generation === this._generation) {
        if (this._getDraftId() === draftId) {
          this._setDraftId(id);
          this._seenAt = updated_at;
          if (result.kept_both) {
            this.keptBoth = true;
            this._other = draftId;
            this._onKeptBoth();
          }
        }
        this._sayEnded("saved_now", manual);
        this.lastSavedAt = Date.now();
        this.status = "saved";
        this._startTicking();
        this._keepRetrying(false);
      }
      return true;
    } catch (e) {
      if (generation === this._generation) {
        this._unsaved = true;
        this._sayEnded("failed", manual);
        this.status = "failed";
        this._startTicking();
        // When it failed as the page was going, the page is still here after all.
        this._keepRetrying(leaving || isConnectionError(e));
      }
      // Autosave failures stay quiet (inline status); manual saves surface.
      // Without a request to blame the member is signed out, and core says so.
      if (manual && e.jqXHR) {
        popupAjaxError(e);
      }
      return false;
    }
  }

  // For a member who has the forum read aloud. They hear of the first save, of
  // one that they wait for, of the first that fails, and of the one after that.
  // Every save would break in after each pause in their writing.
  _sayEnded(status, waitedFor) {
    if (waitedFor || status !== this._said) {
      this._say(status);
      this._said = status;
    }
  }

  _say(status) {
    if (!this._tornDown && !isDestroying(this._app)) {
      this._app
        .lookup("service:a11y")
        .announce(i18n(`npn_submissions.form.autosave.${status}`));
    }
  }

  // Save what is still unsaved, after any save that is on its way (a second
  // draft would be made if that one is creating it).
  _flush(options) {
    if (this._unsaved || this._saving) {
      trackSave(this._saveRest(options));
    }
  }

  async _saveRest(options) {
    // No wait when there is nothing to wait for: the page may be on its way out.
    if (this._saving) {
      await this._saving;
    }
    if (this._unsaved) {
      await this.save(options);
    }
  }

  // The page is going for good, so there is no time to wait for a save on its
  // way, and one to a draft that exists can be sent again. beforeunload comes
  // first and leaves the request time to get out: by pagehide the next page may
  // be taking over, and Chrome then drops one now and again. Phones often skip
  // beforeunload, so both are needed.
  @action
  _pageLeaving() {
    if (this._unsaved || (this._saving && this._getDraftId())) {
      this.save({ leaving: true });
    }
  }

  // On a good connection the last words get out with the page, so there is
  // nothing to ask.
  @action
  _beforeUnload(event) {
    const mayBeLost = this.hasPendingChanges && !this._getsOutWithThePage();
    this._pageLeaving();
    if (mayBeLost) {
      event.preventDefault();
    }
  }

  // Nothing tells the page whether that save got through, so this goes by the
  // ones before it.
  _getsOutWithThePage() {
    if (this.status === "failed" || !navigator.onLine) {
      return false;
    }
    if (
      this._saving &&
      (!this._getDraftId() || Date.now() - this._savingSince > SLOW_SAVE_MS)
    ) {
      return false;
    }
    return canOutliveThePage(
      JSON.stringify({ ...this._buildPayload(), ...this.draftParams })
    );
  }

  @action
  _visibilityChanged() {
    if (document.visibilityState === "hidden") {
      this._flush({ leaving: true });
    } else {
      this._maybeConnected();
    }
  }

  @action
  async _maybeConnected() {
    await this.savesDone();
    this._retry();
  }

  @action
  _retry() {
    if (this.status === "failed" && !this._saving && !this._held) {
      this.save();
    }
  }

  // Once the form is gone, this is all that is left of the autosaver. It ends with
  // the app too, or one test would go on in the next.
  _keepRetrying(on) {
    if (on && !this._stopped && !isDestroying(this._app)) {
      this._retryTimer ??= setInterval(this._retry, RETRY_MS);
      this._listen();
      if (this._tornDown && !this._lastWordsDone) {
        trackLastWords(
          new Promise((resolve) => (this._lastWordsDone = resolve))
        );
      }
      return;
    }
    clearInterval(this._retryTimer);
    this._retryTimer = null;
    if (this._tornDown) {
      this._stopListening();
      this._lastWordsDone?.();
      this._lastWordsDone = null;
    }
  }

  // Listening twice is the same as once.
  _listen() {
    window.addEventListener("beforeunload", this._beforeUnload);
    window.addEventListener("pagehide", this._pageLeaving);
    window.addEventListener("online", this._maybeConnected);
    document.addEventListener("visibilitychange", this._visibilityChanged);
  }

  _stopListening() {
    window.removeEventListener("beforeunload", this._beforeUnload);
    window.removeEventListener("pagehide", this._pageLeaving);
    window.removeEventListener("online", this._maybeConnected);
    document.removeEventListener("visibilitychange", this._visibilityChanged);
  }

  // Stop autosaving (e.g. after a successful submit) without tearing down so the
  // final status remains visible until the route changes.
  stop() {
    this._stopped = true;
    this._unsaved = false;
    this.unanswered = null;
    this._clearTimers();
  }

  // The form is going away. Its last words go with one more save.
  teardown() {
    this._tornDown = true;
    this.unanswered = null;
    this._clearTimers();
    this._flush();
  }

  // Discard any pending/in-flight save and return to the idle state, ready for a
  // brand-new submission (used by the form's "Start New" action). Does NOT stop
  // autosaving — the new submission will autosave once it has meaningful content.
  reset() {
    this._generation += 1;
    this._clearTimers();
    this._unsaved = false;
    this._saving = null;
    this.savingNow = null;
    this.status = "idle";
    this.lastSavedAt = null;
    this.tick = 0;
    this.opened();
  }

  // Only save once there's something worth saving, unless a draft already exists
  // (then keep it current).
  _shouldSave() {
    return !!this._getDraftId() || this._hasContent();
  }

  _startTicking() {
    if (this._tickTimer || this._stopped || this._tornDown) {
      return;
    }
    // A plain timer: test helpers wait for every run-loop timer, so each save in
    // a test would hold it up for a minute.
    this._tickTimer = setInterval(() => {
      this.tick++;
      this._retry();
    }, TICK_MS);
  }

  _cancelDebounce() {
    if (this._debounce) {
      cancel(this._debounce);
      this._debounce = null;
    }
  }

  _clearTimers() {
    this._cancelDebounce();
    clearInterval(this._tickTimer);
    this._tickTimer = null;
    this._keepRetrying(false);
  }
}

function sendDraft(draftId, payload, leaving) {
  const url = draftId ? `${DRAFTS_URL}/${draftId}` : DRAFTS_URL;
  const type = draftId ? "PUT" : "POST";
  const body = JSON.stringify(payload);
  if (leaving && canOutliveThePage(body)) {
    return sendAsThePageGoes(url, type, body);
  }
  return ajax(url, {
    type,
    contentType: "application/json",
    data: body,
    // Without this a request that never got through (a dropped connection) is
    // neither done nor failed, and everything that waits for it waits for good.
    ignoreUnsent: false,
    timeout: DRAFTS_TIMEOUT_MS,
  });
}

function canOutliveThePage(body) {
  return (
    !!Session.currentProp("csrfToken") &&
    new Blob([body]).size <= KEEPALIVE_MAX_BYTES
  );
}

// ajax() has no way to ask for this: a browser drops its requests with the page.
async function sendAsThePageGoes(url, method, body) {
  const response = await fetch(getURL(url), {
    method,
    keepalive: true,
    headers: {
      "Content-Type": "application/json",
      "X-CSRF-Token": Session.currentProp("csrfToken"),
      "X-Requested-With": "XMLHttpRequest",
    },
    body,
  });
  if (!response.ok) {
    throw new Error(`draft not saved: ${response.status}`);
  }
  return response.json();
}
