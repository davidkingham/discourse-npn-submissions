import { tracked } from "@glimmer/tracking";
import { render, settled, waitUntil } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnField from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-field";

class State {
  @tracked value = "";
}

// Copied web text (a Wikipedia paragraph) arrives as HTML. In Markdown mode
// core converts it and, by default, sends it to the main composer, which isn't
// open on the submission forms. It has to land in the field instead.
module("Integration | Component | npn-field paste", function (hooks) {
  setupRenderingTest(hooks);

  test("pasting copied web text fills the box", async function (assert) {
    this.siteSettings.enable_rich_text_paste = true;
    const state = new State();
    const onChange = (event) => (state.value = event.target.value);

    await render(
      <template>
        <NpnField
          @fieldId="npn-field-paste"
          @label="Story"
          @value={{state.value}}
          @onChange={{onChange}}
        />
      </template>
    );

    const textarea = document.querySelector("textarea.d-editor-input");
    assert.dom(textarea).exists("the field is in Markdown mode");

    const html =
      "<p>The <b>red fox</b> is the largest of the true foxes.<sup><a href='#cite'>[1]</a></sup></p>";
    const plain = "The red fox is the largest of the true foxes.[1]";
    const event = new Event("paste", { cancelable: true, bubbles: true });
    event.clipboardData = {
      types: ["text/plain", "text/html"],
      files: [],
      items: [],
      getData: (type) => (type === "text/html" ? html : plain),
    };
    textarea.dispatchEvent(event);

    await waitUntil(() => state.value.includes("red fox"), { timeout: 2000 });
    await settled();

    assert.true(state.value.includes("**red fox**"), "the paste arrives");
  });
});
