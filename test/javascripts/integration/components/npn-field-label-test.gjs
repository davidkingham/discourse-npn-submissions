import { tracked } from "@glimmer/tracking";
import { click, find, render, settled, waitFor } from "@ember/test-helpers";
import { module, test } from "qunit";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnField from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-field";

const BOX = "#npn-field-story";
const NAME = "Story behind the photograph (required)";

class State {
  @tracked value = "";
}

// The name a screen reader reads for the box, from the elements it points to.
function accessibleName() {
  return find(BOX)
    .getAttribute("aria-labelledby")
    ?.split(" ")
    .map((id) => document.getElementById(id)?.textContent)
    .join(" ")
    .replace(/\s+/g, " ")
    .trim();
}

module("Integration | Component | npn-field label", function (hooks) {
  setupRenderingTest(hooks);

  async function renderField(context, mode) {
    context.currentUser.set(
      "user_option.composition_mode",
      USER_OPTION_COMPOSITION_MODES[mode]
    );
    const state = new State();
    const onChange = (event) => (state.value = event.target.value);
    await render(
      <template>
        <NpnField
          @fieldId="npn-field-story"
          @label="Story behind the photograph"
          @required={{true}}
          @value={{state.value}}
          @onChange={{onChange}}
        />
      </template>
    );
    return state;
  }

  [
    ["rich", "div"],
    ["markdown", "textarea"],
  ].forEach(([mode, tag]) => {
    test(`${mode} editor: the heading focuses and names the box`, async function (assert) {
      const state = await renderField(this, mode);
      assert.dom(BOX).hasTagName(tag);
      assert.dom(BOX).isNotFocused();

      await click("#npn-field-story-label");
      assert.dom(BOX).isFocused("a click on the heading focuses the box");
      assert.strictEqual(accessibleName(), NAME);

      state.value = "Frost on the reeds.";
      await settled();
      assert.strictEqual(
        accessibleName(),
        NAME,
        "the name stays once there is text"
      );
    });
  });

  test("dragging to select words in the heading leaves the cursor alone", async function (assert) {
    await renderField(this, "rich");

    window.getSelection().selectAllChildren(find("#npn-field-story-label"));
    await click("#npn-field-story-label", { detail: 1 });
    assert.dom(BOX).isNotFocused();

    window.getSelection().selectAllChildren(find("#npn-field-story-label"));
    await click("#npn-field-story-label", { detail: 2 });
    assert.dom(BOX).isFocused("a double click still goes to the box");
  });

  test("the box keeps its name when the member switches editors", async function (assert) {
    await renderField(this, "rich");

    await click(".composer-toggle-switch");
    await waitFor(`textarea${BOX}`);
    assert.strictEqual(accessibleName(), NAME);

    await click(".composer-toggle-switch");
    await waitFor(`div${BOX}`);
    assert.strictEqual(accessibleName(), NAME);
  });
});
