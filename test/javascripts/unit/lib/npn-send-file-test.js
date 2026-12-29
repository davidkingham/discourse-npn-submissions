import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import sinon from "sinon";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import {
  sendFile,
  wentSilent,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-send-file";
import { isConnectionError } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-upload-size";

const MINUTE = 60000;

module("Unit | Lib | npn-send-file", function (hooks) {
  setupTest(hooks);

  hooks.beforeEach(function () {
    this.clock = sinon.useFakeTimers({
      toFake: ["setTimeout", "clearTimeout"],
    });
    pretender.post("/uploads.json", (request) => {
      this.request = request;
      return new Promise((resolve) => (this.answer = resolve));
    });
    this.send = async (bytes = 1000) => {
      this.state = "on its way";
      sendFile(new File([new Uint8Array(bytes)], "reeds.png")).then(
        (upload) => {
          this.state = "done";
          this.upload = upload;
        },
        (error) => {
          this.state = "given up";
          this.error = error;
        }
      );
      await this.after(0);
    };
    // What the browser says about the file on its way.
    this.browser = (type) => this.request.upload.dispatchEvent(new Event(type));
    this.after = async (ms) => {
      this.clock.tick(ms);
      // Promises settle without a timer.
      for (let i = 0; i < 20; i++) {
        await null;
      }
      return this.state;
    };
  });

  hooks.afterEach(function () {
    this.clock.restore();
  });

  test("a file that never gets going is given up after two minutes", async function (assert) {
    await this.send();
    assert.strictEqual(await this.after(2 * MINUTE - 1), "on its way");
    assert.strictEqual(await this.after(1), "given up");
    assert.true(this.request.aborted);
    assert.true(isConnectionError(this.error));
    assert.true(wentSilent(this.error));
  });

  test("a slow file has all the time it needs while it moves", async function (assert) {
    await this.send();
    for (let i = 0; i < 30; i++) {
      assert.strictEqual(await this.after(2 * MINUTE - 1), "on its way");
      this.browser("progress");
    }
    assert.strictEqual(await this.after(2 * MINUTE), "given up", "it stopped");
  });

  test("the last of a large file has time to get through a slow line", async function (assert) {
    await this.send(2900000);
    this.browser("progress");
    this.browser("load");
    assert.strictEqual(await this.after(5 * MINUTE), "on its way");
    this.answer(response({ id: 7 }));
    await this.after(1);
    await this.after(1);
    assert.strictEqual(this.state, "done");
    assert.strictEqual(this.upload.id, 7);
  });

  test("the answer to a small file doesn't take that long", async function (assert) {
    await this.send(40000);
    this.browser("load");
    assert.strictEqual(await this.after(MINUTE), "on its way");
    assert.strictEqual(await this.after(MINUTE / 6), "given up");
  });

  test("a line that is cut isn't a silent one", async function (assert) {
    await this.send();
    this.request.onerror(new Event("error"));
    assert.strictEqual(await this.after(1), "given up");
    assert.true(isConnectionError(this.error));
    assert.false(wentSilent(this.error));
  });
});
