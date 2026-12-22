import { module, test } from "qunit";
import {
  aspectOf,
  currentRowCounts,
  fitRowCounts,
  layoutWall,
  resolveHang,
  serializeHang,
  stepRowCount,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-wall-layout";

module("Unit | NPN Submissions | images in each row", function () {
  const prints = (count) =>
    Array.from({ length: count }, (_, i) => ({
      upload_id: 10 + i,
      width: 1500,
      height: 1000,
    }));
  const countsFor = (hang, intent, images) =>
    currentRowCounts(images.map(aspectOf), resolveHang(hang, intent, images));

  test("hangs the rows the photographer set", function (assert) {
    const images = prints(11);
    const hang = resolveHang(
      { layout: "rows", row_counts: [4, 3, 4] },
      "gallery",
      images
    );
    const wall = layoutWall(images.map(aspectOf), hang);
    const tops = [...new Set(wall.boxes.map((box) => box.y))];

    assert.deepEqual(
      tops.map((y) => wall.boxes.filter((box) => box.y === y).length),
      [4, 3, 4]
    );
    assert.deepEqual(
      wall.boxes.map((box) => box.index),
      images.map((_, i) => i),
      "the prints stay in order"
    );
  });

  test("rows are worked out until they are set", function (assert) {
    assert.strictEqual(
      resolveHang({ layout: "rows" }, "gallery", prints(11)).rowCounts,
      null
    );
    assert.deepEqual(
      countsFor({ layout: "rows" }, "gallery", prints(11)),
      [4, 4, 3]
    );
    assert.deepEqual(
      countsFor({ layout: "rows" }, "gallery", prints(10)),
      [5, 5]
    );
  });

  test("set rows stay put as images are added and removed", function (assert) {
    assert.deepEqual(fitRowCounts([4, 3, 4], 13), [4, 3, 6]);
    assert.deepEqual(fitRowCounts([4, 3, 4], 9), [4, 3, 2]);
    assert.deepEqual(fitRowCounts([4, 3, 4], 7), [4, 3]);
    assert.deepEqual(fitRowCounts([4, 3, 4], 2), [2]);
  });

  test("unusable counts are ignored", function (assert) {
    [null, [], [4, 0], [4, -1], [4, "3"], [2.5], "4,3"].forEach((saved) =>
      assert.strictEqual(fitRowCounts(saved, 11), null)
    );
  });

  test("a step moves one print to or from the next row", function (assert) {
    assert.deepEqual(stepRowCount([4, 4, 3], 1, -1), [4, 3, 4]);
    assert.deepEqual(stepRowCount([4, 4, 3], 0, 1), [5, 3, 3]);
    assert.deepEqual(stepRowCount([4, 4, 3], 2, 1), [4, 3, 4]);
    assert.deepEqual(stepRowCount([4, 4], 1, -1), [4, 3, 1], "a new row");
    assert.deepEqual(stepRowCount([4, 1], 0, 1), [5], "an emptied row goes");
    assert.deepEqual(stepRowCount([1, 4], 0, -1), [5]);
  });

  test("a step that can't be made changes nothing", function (assert) {
    const one = [5];
    const lastSingle = [4, 1];
    assert.strictEqual(stepRowCount(one, 0, 1), one);
    assert.strictEqual(stepRowCount(lastSingle, 1, -1), lastSingle);
  });

  test("only the rows layout of a show or web page uses them", function (assert) {
    const images = prints(8);
    const saved = (layout) => ({ layout, row_counts: [3, 5] });

    assert.deepEqual(countsFor(saved("rows"), "web", images), [3, 5]);
    assert.strictEqual(
      resolveHang(saved("rows"), "magazine", images).rowCounts,
      null
    );
    assert.strictEqual(
      resolveHang(saved("lead"), "gallery", images).rowCounts,
      null
    );
    assert.deepEqual(
      countsFor(saved("line"), "gallery", images),
      [8],
      "one line stays one line"
    );
  });

  test("other changes keep the saved counts", function (assert) {
    const images = prints(9);
    const saved = { layout: "rows", row_counts: [4, 3, 4] };
    const hang = resolveHang(saved, "gallery", images);

    assert.deepEqual(
      serializeHang({ ...hang, wall: "charcoal" }, images, saved).row_counts,
      [4, 3, 4]
    );
  });
});
