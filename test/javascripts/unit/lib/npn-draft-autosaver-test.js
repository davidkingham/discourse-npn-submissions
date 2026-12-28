import { settled, waitUntil } from "@ember/test-helpers";
import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import sinon from "sinon";
import Session from "discourse/models/session";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import { i18n } from "discourse-i18n";
import NpnDraftAutosaver from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-draft-autosaver";
import {
  saveBetween,
  savesSettled,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-draft-requests";

const DRAFTS = "/npn-submissions/drafts";

// Whether the browser would ask before it leaves or reloads the page.
function asksFirst() {
  const event = new Event("beforeunload", { cancelable: true });
  window.dispatchEvent(event);
  return event.defaultPrevented;
}

// A form with one box, and the server's side of its drafts.
module("Unit | Lib | npn-draft-autosaver", function (hooks) {
  setupTest(hooks);

  hooks.beforeEach(function () {
    this.form = { text: "", draftId: null };
    this.requests = [];
    this.autosaver = new NpnDraftAutosaver({
      buildPayload: () => ({ text: this.form.text }),
      hasContent: () => this.form.text.length > 0,
      getDraftId: () => this.form.draftId,
      setDraftId: (id) => (this.form.draftId = id),
      onKeptBoth: () => this.listed++,
    });
    this.listed = 0;
    this.type = (text) => {
      this.form.text = text;
      this.autosaver.schedule();
    };

    // Each request waits in `answers` when the test wants to hold it open.
    this.answers = null;
    const answer = (request, body) => {
      const { text, form_key, seen_at } = JSON.parse(request.requestBody);
      this.requests.push({
        method: request.method,
        text,
        form_key,
        seen_at,
        csrf: request.requestHeaders["X-CSRF-Token"],
      });
      if (this.offline) {
        // What a browser does when the connection drops: no status at all.
        setTimeout(() => request.onerror(new Event("error")));
        return new Promise(() => {});
      }
      const reply = this.failing ? response(500, {}) : response(body);
      return this.answers
        ? new Promise((resolve) => this.answers.push(() => resolve(reply)))
        : reply;
    };
    pretender.post(DRAFTS, (request) =>
      answer(request, { submission: { id: 7 } })
    );
    pretender.put(`${DRAFTS}/:id`, (request) =>
      answer(request, {
        submission: {
          id: this.newId ?? Number(request.params.id),
          updated_at: "2026-12-23T10:05:00.000Z",
        },
        kept_both: this.keptBoth,
      })
    );
    this.sent = () => this.requests.map(({ method, text }) => [method, text]);
  });

  hooks.afterEach(function () {
    this.clock?.restore();
    this.autosaver.stop();
    this.autosaver.teardown();
  });

  test("says when everything is saved", async function (assert) {
    assert.false(this.autosaver.hasPendingChanges);
    this.type("Reeds");
    assert.true(this.autosaver.hasPendingChanges);
    await this.autosaver.saveNow();
    assert.false(this.autosaver.hasPendingChanges, "nothing is left to save");

    this.failing = true;
    this.type("Reeds and ice");
    await this.autosaver.save();
    assert.true(this.autosaver.hasPendingChanges, "a failed save is unsaved");
  });

  test("reads aloud the saves that a member needs to hear of", async function (assert) {
    const heard = () => {
      const texts = this.owner
        .lookup("service:a11y")
        .announcementHistory.map(({ text }) => text);
      return texts.slice(before);
    };
    const words = (status) => i18n(`npn_submissions.form.autosave.${status}`);
    let before = 0;
    const save = async (text, how = () => this.autosaver.save()) => {
      before += heard().length;
      this.type(text);
      await how();
      await settled();
    };

    await save("Reeds");
    assert.deepEqual(heard(), [words("saved_now")], "the first one");
    await save("Reeds and ice");
    assert.deepEqual(heard(), [], "not the ones after it");
    assert.strictEqual(this.autosaver.status, "saved", "which still show");

    this.failing = true;
    await save("Reeds and frost");
    assert.deepEqual(heard(), [words("failed")], "one that fails");
    await save("Reeds and fog");
    assert.deepEqual(heard(), [], "but not again while it goes on");
    this.failing = false;
    await save("Reeds and snow");
    assert.deepEqual(heard(), [words("saved_now")], "that it works again");

    await save("Reeds and hail", () => this.autosaver.saveNow());
    assert.strictEqual(heard().at(-1), words("saved_now"), "a press");

    this.autosaver.opened({ id: 8 });
    await save("Ferns");
    assert.deepEqual(
      heard(),
      [words("saved_now")],
      "the first in another draft"
    );

    before += heard().length;
    this.type("Reeds and rain");
    this.autosaver.teardown();
    await savesSettled();
    await settled();
    assert.deepEqual(heard(), [], "nothing once the form is gone");
  });

  test("saves the last words when the form is torn down", async function (assert) {
    this.type("Reeds");
    this.autosaver.teardown();
    await savesSettled();
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
  });

  test("sends nothing on the way out when all is saved", async function (assert) {
    this.type("Reeds");
    await this.autosaver.saveNow();
    window.dispatchEvent(new Event("pagehide"));
    this.autosaver.teardown();
    await savesSettled();
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
  });

  test("saves as the page goes away, with a request that outlives it", async function (assert) {
    Session.currentProp("csrfToken", "a-token");
    const realFetch = window.fetch;
    let keepalive;
    window.fetch = (url, options) => {
      keepalive = options.keepalive;
      return realFetch(url, options);
    };
    try {
      this.type("Reeds");
      window.dispatchEvent(new Event("pagehide"));
      await savesSettled();
    } finally {
      window.fetch = realFetch;
    }

    assert.true(keepalive);
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
    assert.strictEqual(this.requests[0].csrf, "a-token");
    assert.strictEqual(
      this.form.draftId,
      7,
      "a page that comes back goes on with the same draft"
    );
  });

  test("makes one draft when the browser announces the leaving twice", async function (assert) {
    this.type("Reeds");
    window.dispatchEvent(new Event("beforeunload"));
    window.dispatchEvent(new Event("pagehide"));
    await savesSettled();
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
  });

  test("sends work too long for such a request the ordinary way", async function (assert) {
    Session.currentProp("csrfToken", "a-token");
    const realFetch = window.fetch;
    let fetched = false;
    window.fetch = (...args) => {
      fetched = true;
      return realFetch(...args);
    };
    try {
      this.type("Reeds ".repeat(11000));
      window.dispatchEvent(new Event("pagehide"));
      await savesSettled();
    } finally {
      window.fetch = realFetch;
    }
    assert.false(fetched);
    assert.strictEqual(this.requests.length, 1);
  });

  test("leaving while the draft is being made doesn't make a second one", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    this.autosaver.saveNow();
    await waitUntil(() => this.answers.length === 1);

    this.type("Reeds and ice");
    this.autosaver.teardown();
    const finishFirst = this.answers.pop();
    this.answers = null;
    finishFirst();
    await savesSettled();

    assert.deepEqual(this.sent(), [
      ["POST", "Reeds"],
      ["PUT", "Reeds and ice"],
    ]);
  });

  test("Save Draft waits for a save on its way", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    this.autosaver.save();
    await waitUntil(() => this.answers.length === 1);
    this.type("Reeds and ice");
    const saved = this.autosaver.saveNow();
    const finishFirst = this.answers.pop();
    this.answers = null;
    finishFirst();
    await saved;

    assert.deepEqual(this.sent(), [
      ["POST", "Reeds"],
      ["PUT", "Reeds and ice"],
    ]);
  });

  test("Save Draft pressed again is the same save", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    const first = this.autosaver.saveNow();
    assert.strictEqual(this.autosaver.saveNow(), first);
    assert.strictEqual(this.autosaver.savingNow, first);
    await waitUntil(() => this.answers.length === 1);
    this.answers.pop()();
    await first;
    assert.strictEqual(this.autosaver.savingNow, null);
    assert.strictEqual(this.requests.length, 1);

    this.answers = null;
    await this.autosaver.saveNow();
    assert.strictEqual(this.requests.length, 2, "and then a new one");
  });

  test("Save Draft says when there is nothing to save yet", async function (assert) {
    await this.autosaver.saveNow();
    await settled();
    assert.strictEqual(this.autosaver.status, "empty");
    assert.deepEqual(this.sent(), [], "no empty draft is made");
    assert.strictEqual(
      this.owner.lookup("service:a11y").announcementHistory.at(-1).text,
      i18n("npn_submissions.form.autosave.empty"),
      "also to a member who has the forum read aloud"
    );

    this.type("R");
    assert.strictEqual(this.autosaver.status, "idle", "now there is something");
    await this.autosaver.saveNow();
    assert.strictEqual(this.autosaver.status, "saved");

    this.autosaver.reset();
    this.form.text = "";
    this.form.draftId = null;
    await this.autosaver.saveNow();
    this.autosaver.opened({ id: 9 });
    assert.strictEqual(this.autosaver.status, "idle", "nor for another draft");
  });

  test("a submission waits for Save Draft, too", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    this.autosaver.save();
    await waitUntil(() => this.answers.length === 1);
    this.type("Reeds and ice");
    this.autosaver.saveNow();
    let held = false;
    const holding = this.autosaver.hold().then(() => (held = true));

    this.answers.pop()();
    await waitUntil(() => this.answers.length === 1);
    assert.false(held, "Save Draft is still on its way");
    while (!held) {
      this.answers.pop()?.();
      await Promise.race([holding, new Promise((next) => setTimeout(next))]);
    }

    assert.false(this.autosaver.isSaving, "nothing is on its way");
    assert.deepEqual(this.sent()[0], ["POST", "Reeds"]);
    assert.deepEqual(this.sent().at(-1), ["PUT", "Reeds and ice"]);
  });

  test("settles only when the save of a submission is done, too", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    this.autosaver.save();
    await waitUntil(() => this.answers.length === 1);
    this.type("Reeds and ice");
    this.failing = true;
    let ready;
    const holding = this.autosaver.hold();
    const settling = this.autosaver.settle().then((saved) => (ready = saved));

    this.answers.pop()();
    await waitUntil(() => this.answers.length === 1);
    this.failing = false;
    while (ready === undefined) {
      this.answers.pop()?.();
      await Promise.race([settling, new Promise((next) => setTimeout(next))]);
    }
    assert.true(ready);
    assert.false(this.autosaver.hasPendingChanges, "nothing can get lost");
    assert.true(this.sent().length > 2, "saved again after it failed");

    this.answers.pop()?.();
    this.answers = null;
    await holding;
  });

  test("gives a submission a draft to use up, and makes no other", async function (assert) {
    this.type("Reeds");
    await this.autosaver.hold();
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
    assert.strictEqual(this.form.draftId, 7);

    this.autosaver.stop();
    this.autosaver.release();
    this.autosaver.teardown();
    await savesSettled();
    assert.strictEqual(this.requests.length, 1, "nor once it is accepted");
  });

  test("makes no draft during a submission that couldn't be given one", async function (assert) {
    this.failing = true;
    this.type("Reeds");
    await this.autosaver.hold();
    this.failing = false;
    this.type("Reeds and ice");
    window.dispatchEvent(new Event("pagehide"));
    await settled();
    assert.deepEqual(this.sent(), [["POST", "Reeds"]]);
  });

  test("a dropped connection holds up nothing, and the words go next time", async function (assert) {
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    assert.strictEqual(this.autosaver.status, "failed");
    await savesSettled();

    this.offline = false;
    assert.true(await this.autosaver.settle());
    assert.deepEqual(this.sent(), [
      ["POST", "Reeds"],
      ["POST", "Reeds"],
    ]);
  });

  test("a failed save goes again by itself", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.clock.tick(60000);
    await savesSettled();
    assert.strictEqual(this.autosaver.status, "failed", "still no connection");

    this.offline = false;
    this.clock.tick(60000);
    await savesSettled();
    assert.strictEqual(this.autosaver.status, "saved");
    assert.strictEqual(this.form.draftId, 7);

    this.clock.tick(180000);
    await savesSettled();
    assert.strictEqual(this.requests.length, 3, "and then no more");
  });

  test("a save that the server refused waits its minute", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.failing = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.clock.tick(50000);
    await savesSettled();
    assert.strictEqual(this.requests.length, 1);

    this.clock.tick(10000);
    await savesSettled();
    assert.strictEqual(this.requests.length, 2);
  });

  test("saves again soon while the connection is down", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();

    this.clock.tick(10000);
    assert.strictEqual(
      this.autosaver.status,
      "failed",
      "doesn't flicker between Saving and Failed"
    );
    await savesSettled();

    this.offline = false;
    this.clock.tick(10000);
    await savesSettled();
    assert.strictEqual(this.autosaver.status, "saved");
    assert.strictEqual(this.requests.length, 3);
  });

  test("saves at once when the browser says that the connection is back", async function (assert) {
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();

    window.dispatchEvent(new Event("online"));
    await waitUntil(() => this.requests.length === 2);
    // It's back while that one is still finding out that it wasn't.
    this.offline = false;
    window.dispatchEvent(new Event("online"));
    await waitUntil(() => this.autosaver.status === "saved");
    assert.strictEqual(this.requests.length, 3);

    window.dispatchEvent(new Event("online"));
    await savesSettled();
    assert.strictEqual(this.requests.length, 3, "nothing left to save");
  });

  test("saves at once when the member comes back to the page", async function (assert) {
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.offline = false;
    document.dispatchEvent(new Event("visibilitychange"));
    await waitUntil(() => this.autosaver.status === "saved");
    assert.strictEqual(this.requests.length, 2);
  });

  test("goes on trying when the form is gone before the connection is back", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.autosaver.teardown();
    await savesSettled();
    assert.true(asksFirst(), "the words would be lost with the page");
    await savesSettled();

    this.offline = false;
    this.clock.tick(10000);
    await savesSettled();
    assert.deepEqual(this.sent(), Array(4).fill(["POST", "Reeds"]));
    assert.false(asksFirst());

    this.clock.tick(180000);
    window.dispatchEvent(new Event("online"));
    await savesSettled();
    assert.strictEqual(this.requests.length, 4, "and then no more");
  });

  test("gives up when the form is gone and the server refuses its words", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.failing = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.autosaver.teardown();
    await savesSettled();
    this.clock.tick(180000);
    await savesSettled();
    assert.strictEqual(this.requests.length, 2, "one save, one on leaving");
    assert.false(asksFirst());
  });

  test("lets an upload go ahead when nothing is left to save", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    this.autosaver.teardown();
    await savesSettled();
    let saved = false;
    saveBetween(async () => (saved = true));
    await savesSettled();
    assert.false(saved, "the words come first");

    // As when the form was empty but for a file that didn't make it.
    this.form.text = "";
    this.offline = false;
    this.clock.tick(10000);
    await waitUntil(() => saved);
    assert.true(saved);
    assert.deepEqual(this.sent(), Array(2).fill(["POST", "Reeds"]));
  });

  test("asks before the page goes when the last save failed", async function (assert) {
    assert.false(asksFirst(), "nothing to lose");

    this.offline = true;
    this.type("Reeds");
    await this.autosaver.save();
    assert.true(asksFirst());
    await savesSettled();
    assert.true(asksFirst(), "the save sent meanwhile failed too");

    this.offline = false;
    await this.autosaver.saveNow();
    assert.false(asksFirst());
  });

  test("doesn't ask on a good connection, where the last words get out", async function (assert) {
    Session.currentProp("csrfToken", "a-token");
    this.type("Reeds");
    await this.autosaver.saveNow();
    this.type("Reeds and ice");
    assert.false(asksFirst());
    await savesSettled();
    assert.deepEqual(this.sent().at(-1), ["PUT", "Reeds and ice"]);
  });

  test("asks when the last words can't get out with the page", async function (assert) {
    Session.currentProp("csrfToken", "a-token");
    this.type("Reeds ".repeat(11000));
    assert.true(asksFirst(), "too long for such a request");
    await savesSettled();

    Session.currentProp("csrfToken", null);
    this.type("Reeds");
    assert.true(asksFirst(), "no token to send it with");
  });

  test("asks while a save takes long", async function (assert) {
    Session.currentProp("csrfToken", "a-token");
    this.type("Reeds");
    await this.autosaver.saveNow();
    this.answers = [];
    this.type("Reeds and ice");
    this.autosaver.save();
    await waitUntil(() => this.answers.length === 1);
    assert.false(asksFirst(), "it has only just begun");

    const later = Date.now() + 4000;
    this.clock = sinon.stub(Date, "now").returns(later);
    assert.true(asksFirst());
    this.clock.restore();
    this.answers.forEach((finish) => finish());
    this.answers = null;
    await savesSettled();
  });

  test("goes on with the draft the server kept the words in", async function (assert) {
    // The draft was discarded in another tab, so the server made a new one.
    this.form.draftId = 5;
    this.newId = 9;
    this.type("Reeds");
    await this.autosaver.saveNow();
    assert.strictEqual(this.form.draftId, 9);
  });

  test("tells the server what it knows of the draft", async function (assert) {
    this.type("Reeds");
    await this.autosaver.saveNow();
    this.type("Reeds and ice");
    await this.autosaver.saveNow();
    const [first, second] = this.requests;
    assert.true(first.form_key.length > 20);
    assert.strictEqual(second.form_key, first.form_key, "one key per draft");

    this.form.draftId = 5;
    this.autosaver.opened({ updated_at: "2026-12-23T10:00:00.000Z" });
    this.type("Fog");
    await this.autosaver.saveNow();
    await this.autosaver.saveNow();
    const [, , third, fourth] = this.requests;
    assert.notStrictEqual(third.form_key, first.form_key);
    assert.strictEqual(third.seen_at, "2026-12-23T10:00:00.000Z");
    assert.strictEqual(fourth.seen_at, "2026-12-23T10:05:00.000Z");

    this.form.draftId = null;
    this.autosaver.reset();
    this.type("Frost");
    await this.autosaver.saveNow();
    const fifth = this.requests.at(-1);
    assert.notStrictEqual(fifth.form_key, third.form_key);
    assert.strictEqual(fifth.seen_at, undefined);
  });

  test("goes on with a second draft when another device changed the first", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    this.keptBoth = true;
    this.type("Reeds");
    await this.autosaver.save();
    assert.strictEqual(this.form.draftId, 9);
    assert.true(this.autosaver.keptBoth);
    assert.strictEqual(this.listed, 1, "the other one is offered");

    this.keptBoth = false;
    this.type("Reeds and ice");
    await this.autosaver.save();
    assert.true(this.autosaver.keptBoth, "still said");

    this.autosaver.opened();
    assert.false(this.autosaver.keptBoth);
  });

  test("holds a submission back once when another device changed the draft", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    this.keptBoth = true;
    this.type("Reeds");
    assert.strictEqual(await this.autosaver.hold(), 5, "the other version");
    this.autosaver.release();

    this.keptBoth = false;
    assert.strictEqual(await this.autosaver.hold(), null);
  });

  test("holds a submission back too when both were kept before it", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    this.keptBoth = true;
    this.type("Reeds");
    await this.autosaver.saveNow();

    this.keptBoth = false;
    this.type("Reeds and ice");
    await this.autosaver.saveNow();
    assert.strictEqual(await this.autosaver.hold(), 5);
    this.autosaver.release();
    assert.true(this.autosaver.keptBoth, "the note stays");
    assert.strictEqual(await this.autosaver.hold(), null);
    this.autosaver.release();

    this.keptBoth = true;
    this.type("Fog");
    await this.autosaver.saveNow();
    this.keptBoth = false;
    this.autosaver.opened({ updated_at: "2026-12-23T10:00:00.000Z" });
    assert.strictEqual(
      await this.autosaver.hold(),
      null,
      "not for another draft"
    );
  });

  test("the next form asks when this one hands its draft over", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    this.keptBoth = true;
    this.type("Reeds");
    await this.autosaver.settle();
    this.autosaver.handOver();

    this.keptBoth = false;
    this.autosaver.opened();
    this.autosaver.opened({ id: 9 });
    assert.true(this.autosaver.keptBoth);
    assert.strictEqual(await this.autosaver.hold(), 5);
    this.autosaver.release();

    this.autosaver.opened({ id: 9 });
    assert.false(this.autosaver.keptBoth, "only the next one");
  });

  test("says only what the last settling found", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    this.keptBoth = true;
    this.type("Reeds");
    assert.true(await this.autosaver.settle());
    assert.true(this.autosaver.keptBoth);
    assert.true(await this.autosaver.settle());
    assert.false(this.autosaver.keptBoth);
  });

  test("sees that a submission's draft is still there", async function (assert) {
    this.form.draftId = 5;
    this.newId = 9;
    await this.autosaver.hold();
    assert.strictEqual(this.form.draftId, 9);
  });

  test("a failed save isn't tried again during a submission", async function (assert) {
    this.clock = sinon.useFakeTimers({
      toFake: ["setInterval", "clearInterval"],
    });
    this.form.draftId = 5;
    this.offline = true;
    this.type("Reeds");
    await this.autosaver.hold();
    this.clock.tick(60000);
    await savesSettled();
    assert.strictEqual(this.requests.length, 1);
  });

  test("doesn't call it saved when the member is signed out", async function (assert) {
    // Core's ajax() then resolves with nothing.
    pretender.put(`${DRAFTS}/:id`, () => [200, {}, ""]);
    this.form.draftId = 5;
    this.type("Reeds");
    await this.autosaver.saveNow();
    assert.strictEqual(this.autosaver.status, "failed");
    assert.true(this.autosaver.hasPendingChanges);
  });

  test("words typed while another draft is on its way are saved too", async function (assert) {
    this.answers = [];
    this.type("Reeds");
    const settling = this.autosaver.settle();
    await waitUntil(() => this.answers.length === 1);
    this.type("Reeds and ice");
    const finishFirst = this.answers.pop();
    this.answers = null;
    finishFirst();

    assert.true(await settling);
    assert.false(this.autosaver.hasPendingChanges);
    assert.deepEqual(this.sent(), [
      ["POST", "Reeds"],
      ["PUT", "Reeds and ice"],
    ]);
  });

  test("another draft waits for a save that starts as one fails", async function (assert) {
    this.answers = [];
    this.failing = true;
    this.type("Reeds");
    this.autosaver.save();
    await waitUntil(() => this.answers.length === 1);
    // Leaving the tab for a moment, then picking another draft.
    this.autosaver._flush();
    let ready = false;
    const settling = this.autosaver.settle().then((ok) => {
      ready = true;
      return ok;
    });
    this.failing = false;
    this.answers.pop()();
    await waitUntil(() => this.answers.length === 1);
    assert.false(ready, "the second save is still on its way");
    this.answers.pop()();
    assert.true(await settling);
    assert.strictEqual(this.form.draftId, 7);
  });

  test("goes on saving after a submission was refused", async function (assert) {
    this.type("Reeds");
    await this.autosaver.hold();
    this.type("Reeds and ice");
    this.autosaver.release();
    assert.true(this.autosaver.hasPendingChanges);
    await settled();
    assert.deepEqual(
      this.sent(),
      [
        ["POST", "Reeds"],
        ["PUT", "Reeds and ice"],
      ],
      "in the same draft"
    );
  });
});
