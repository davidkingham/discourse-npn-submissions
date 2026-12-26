import { module, test } from "qunit";
import { refuseUnshownKind } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-photo-kind";

module("Unit | Lib | npn-photo-kind", function (hooks) {
  hooks.beforeEach(function () {
    this.alerts = [];
    this.dialog = { alert: (message) => this.alerts.push(message) };
  });

  test("a kind every browser shows goes through", function (assert) {
    ["heron.jpg", "HERON.JPEG", "heron.png", "heron.gif", "heron.webp"].forEach(
      (name) => assert.false(refuseUnshownKind({ name }, this), name)
    );
    assert.false(refuseUnshownKind({ name: "heron" }, this), "no extension");
    assert.false(refuseUnshownKind(null, this), "no file");
    assert.deepEqual(this.alerts, [], "nothing is said");
  });

  test("any other kind is refused and named", function (assert) {
    ["IMG_1.HEIC", "a.b.tif", "heron.psd", "heron.nef", "heron.avif"].forEach(
      (name) => assert.true(refuseUnshownKind({ name }, this), name)
    );
    assert.true(this.alerts[0].includes("HEIC"), "the message names the kind");
    assert.true(this.alerts[1].includes("TIF"), "in capitals");
    assert.strictEqual(this.alerts.length, 5, "one message for each file");
  });
});
