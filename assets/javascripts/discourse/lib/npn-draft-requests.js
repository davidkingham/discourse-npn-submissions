import { next } from "@ember/runloop";
import { ajax } from "discourse/lib/ajax";

// What the forms ask the server about the member's drafts, and in which order.
// Several forms can be at it at once: the one being left saves its last words as
// the next one opens, and an upload can end after both.

export const DRAFTS_URL = "/npn-submissions/drafts";
// On a dead connection a browser can wait for minutes, and the form with it.
// It's safe to send a save again (see DraftStore.save).
export const DRAFTS_TIMEOUT_MS = 30000;

// Every save on its way to the server, from any form on the page.
const saving = new Set();
// Every list of drafts on its way to a form, until the form has used it.
const reading = new Set();
// Every form that the member has left while its last words couldn't be saved, for
// as long as it goes on trying.
const owing = new Set();

export function trackSave(promise) {
  return hold(saving, promise);
}

export function trackLastWords(promise) {
  return hold(owing, promise);
}

// Wait for this before listing the member's drafts, so that going from one
// form straight to another can't list a draft without its last words. The
// form being left saves as it is torn down, which comes after the next one is
// built, hence the wait for the next turn of the run loop.
export async function savesSettled() {
  await new Promise((resolve) => next(resolve));
  while (saving.size) {
    await Promise.allSettled([...saving]);
  }
}

// Undefined when the member is signed out, and core says so.
export async function fetchDrafts() {
  const result = await ajax(DRAFTS_URL, {
    // See isConnectionError() in npn-upload-size.js.
    ignoreUnsent: false,
    timeout: DRAFTS_TIMEOUT_MS,
  });
  return result?.drafts;
}

// Hands the member's drafts to `use`, which may open one of them. No upload is
// put in a draft meanwhile, or the form would open it without that photograph.
export async function readDrafts(use) {
  await savesSettled();
  return hold(reading, fetchDrafts().then(use));
}

// For the list at the top of the form: hands the member's drafts to `use`.
// Resolves to false, with nothing shown, when they couldn't be loaded.
export async function listDrafts(use) {
  try {
    // None when the member is signed out, and core says so.
    await readDrafts((drafts) => use(drafts ?? []));
    return true;
  } catch {
    return false;
  }
}

// For an upload that goes in a draft behind the forms' backs: when no form is
// saving a draft or about to open one, and none that is gone still has words to
// save. Those come without the upload, and would write over it. `save` starts in
// the same turn.
export async function saveBetween(save) {
  do {
    await savesSettled();
    await Promise.allSettled([...reading, ...owing]);
  } while (saving.size || reading.size || owing.size);
  return trackSave(save());
}

function hold(set, promise) {
  set.add(promise);
  const done = () => set.delete(promise);
  promise.then(done, done);
  return promise;
}
