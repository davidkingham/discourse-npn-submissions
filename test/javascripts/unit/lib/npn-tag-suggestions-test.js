import { module, test } from "qunit";
import {
  mainUploadId,
  pendingSuggestions,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-tag-suggestions";

module("Unit | NPN Submissions | tag suggestions", function () {
  test("applied tags drop out of the suggestions", function (assert) {
    assert.deepEqual(
      pendingSuggestions(["birds", "wildlife", "winter"], ["Wildlife"]),
      ["birds", "winter"]
    );
    assert.deepEqual(pendingSuggestions(["birds"], []), ["birds"]);
    assert.deepEqual(pendingSuggestions(null, ["birds"]), []);
    assert.deepEqual(pendingSuggestions(["birds"], null), ["birds"]);
  });

  test("suggestions are made for the main image", function (assert) {
    assert.strictEqual(
      mainUploadId([{ upload: { id: 7 } }, { upload: { id: 9 } }]),
      7
    );
    assert.strictEqual(mainUploadId([]), null);
    assert.strictEqual(mainUploadId(null), null);
  });
});
