import { tracked } from "@glimmer/tracking";
import { click, render, settled } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnHangEditor from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-hang-editor";

const PIXEL =
  "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";

function entries(count) {
  return Array.from({ length: count }, (_, i) => ({
    upload: { id: 10 + i, url: PIXEL, width: 1500, height: 1000 },
  }));
}

class State {
  @tracked hang = { layout: "rows" };
  @tracked images = entries(11);
}

function counts() {
  return [...document.querySelectorAll(".npn-hang-editor__row-count")].map(
    (el) => Number(el.textContent)
  );
}

module("Integration | Component | npn-hang-editor rows", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(async function () {
    const state = (this.state = new State());
    const onChange = (hang) => (state.hang = hang);
    await render(
      <template>
        <NpnHangEditor
          @images={{state.images}}
          @hang={{state.hang}}
          @intent="gallery"
          @onChange={{onChange}}
        />
      </template>
    );
  });

  test("setting the images in each row", async function (assert) {
    assert.deepEqual(counts(), [4, 4, 3], "starts from the automatic rows");
    assert
      .dom(".npn-hang-editor__rows .npn-hang-editor__option")
      .hasAria("pressed", "true", "Automatic is on");

    await click(
      ".npn-hang-editor__row:nth-of-type(3) .npn-hang-editor__row-fewer"
    );
    assert.deepEqual(counts(), [4, 3, 4]);
    assert.deepEqual(this.state.hang.row_counts, [4, 3, 4]);
    assert
      .dom(".npn-hang-editor__rows .npn-hang-editor__option")
      .hasAria("pressed", "false");

    this.state.images = entries(12);
    await settled();
    assert.deepEqual(counts(), [4, 3, 5], "a new image joins the last row");

    await click(".npn-hang-editor__rows .npn-hang-editor__option");
    assert.deepEqual(counts(), [4, 4, 4], "back to automatic");
    assert.strictEqual(this.state.hang.row_counts, null);
  });

  test("only the rows layout shows them", async function (assert) {
    this.state.hang = { layout: "line" };
    await settled();
    assert.dom(".npn-hang-editor__rows").doesNotExist();
  });
});
