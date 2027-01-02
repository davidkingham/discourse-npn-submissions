import { module, test } from "qunit";
import { compareMode } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-raw-file";

module("Unit | Lib | npn-raw-file", function () {
  const landscape = { width: 3000, height: 2000 };

  test("compareMode goes by the shape of the images", function (assert) {
    const almost = { width: 2000, height: 1334 };
    const cropped = { width: 2000, height: 1000 };
    assert.strictEqual(compareMode(null, almost, landscape), "slider");
    assert.strictEqual(compareMode(null, cropped, landscape), "side_by_side");
    assert.strictEqual(compareMode(null, {}, landscape), "side_by_side");
  });

  test("compareMode lets the photographer choose", function (assert) {
    assert.strictEqual(
      compareMode("side_by_side", landscape, landscape),
      "side_by_side"
    );
    assert.strictEqual(compareMode("diagonal", landscape, landscape), "slider");
  });
});
