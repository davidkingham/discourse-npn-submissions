import { tracked } from "@glimmer/tracking";
import {
  click,
  fillIn,
  render,
  triggerEvent,
  waitFor,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnField from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-field";

class State {
  @tracked value = "";
  received = null;
}

const EDITOR = ".npn-field__editor .ProseMirror";
const BOX = ".npn-field__editor textarea.d-editor-input";

// The rich editor has fields of its own inside the text. Each one sends a
// "change" event, and DEditor hands that on as if it were the member's text.
// The description of a photograph is in spec/system/inner_fields_spec.rb.
module("Integration | Component | npn-field inner fields", function (hooks) {
  setupRenderingTest(hooks);

  async function renderField(value) {
    const state = new State();
    state.value = value;
    // DEditor also writes to @value by itself, so the test looks at what the form
    // gets.
    const onChange = (event) =>
      (state.value = state.received = event.target.value);

    await render(
      <template>
        <NpnField
          @fieldId="npn-field-inner"
          @label="Story"
          @value={{state.value}}
          @onChange={{onChange}}
        />
      </template>
    );
    return state;
  }

  test("a code block's language leaves the text alone", async function (assert) {
    const state = await renderField(
      "My page:\n\n```\nputs 1\n```\n\nThat is all."
    );
    await click(".composer-toggle-switch");
    await waitFor(EDITOR);

    await fillIn(`${EDITOR} .code-language-select`, "ruby");

    assert.strictEqual(
      state.received.trim(),
      "My page:\n\n```ruby\nputs 1\n```\n\nThat is all."
    );
    assert.dom(EDITOR).includesText("My page:");
  });

  test("typing in the Markdown box still arrives", async function (assert) {
    const state = await renderField("Is the frost");

    await fillIn(BOX, "Is the frost too bright?");
    await triggerEvent(BOX, "change");

    assert.strictEqual(state.received, "Is the frost too bright?");
  });
});
