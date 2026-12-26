import { module, test } from "qunit";
import { refuseUnshownKind } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-photo-kind";

const JPG = "\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01";

function file(name, start = "") {
  return new File([Uint8Array.from(start, (c) => c.charCodeAt(0))], name);
}

module("Unit | Lib | npn-photo-kind", function (hooks) {
  hooks.beforeEach(function () {
    this.alerts = [];
    this.dialog = { alert: (message) => this.alerts.push(message) };
  });

  test("a kind every browser shows goes through", async function (assert) {
    for (const name of [
      "heron.jpg",
      "HERON.JPEG",
      "heron.png",
      "heron.gif",
      "heron.webp",
      "heron",
    ]) {
      assert.false(await refuseUnshownKind(file(name), this), name);
    }
    assert.false(await refuseUnshownKind(null, this), "no file");
    assert.deepEqual(this.alerts, [], "nothing is said");
  });

  test("so does one under another name", async function (assert) {
    for (const [name, start] of [
      ["heron.jfif", JPG],
      ["IMG_1.HEIC", JPG],
      ["heron.tif", "\x89PNG\r\n\x1a\n"],
      ["heron.bmp", "GIF89a"],
      ["heron.avif", "RIFF\n\x00\x01\xffWEBPVP8 "],
    ]) {
      assert.false(await refuseUnshownKind(file(name, start), this), name);
    }
    assert.deepEqual(this.alerts, [], "nothing is said");
  });

  test("any other kind is refused and named", async function (assert) {
    for (const [name, start] of [
      ["IMG_1.HEIC", "\x00\x00\x00\x18ftypheic"],
      ["a.b.tif", "II*\x00"],
      ["heron.psd", "8BPS"],
      ["heron.nef", "MM\x00*"],
      ["heron.avif", "\x00\x00\x00\x20ftypavif"],
      ["heron.tiff"],
    ]) {
      assert.true(await refuseUnshownKind(file(name, start), this), name);
    }
    assert.true(
      this.alerts[0].includes("HEIC files, the kind that iPhones save"),
      "a HEIC file is explained"
    );
    assert.true(this.alerts[1].includes("TIF files"), "in capitals");
    assert.strictEqual(this.alerts.length, 6, "one message for each file");
  });
});
