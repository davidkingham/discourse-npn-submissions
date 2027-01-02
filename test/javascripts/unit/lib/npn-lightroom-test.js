import { module, test } from "qunit";
import { tagsForKeywords } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-lightroom";

module("Unit | npn-submissions | npn-lightroom", function () {
  test("keywords pick the tags they name, and no others", function (assert) {
    const tags = ["birds", "black-and-white", "landscape"];

    assert.deepEqual(
      tagsForKeywords(["Black and White", " Birds ", "Utah"], tags),
      ["birds", "black-and-white"]
    );
    assert.deepEqual(tagsForKeywords([], tags), []);
    assert.deepEqual(tagsForKeywords(["Birds"], []), []);
  });
});
