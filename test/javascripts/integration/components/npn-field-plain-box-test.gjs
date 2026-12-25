import { tracked } from "@glimmer/tracking";
import { fillIn, render, settled } from "@ember/test-helpers";
import { module, test } from "qunit";
import sinon from "sinon";
import { USER_OPTION_COMPOSITION_MODES } from "discourse/lib/constants";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnField from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-field";
import NpnWritingBox from "discourse/plugins/discourse-npn-submissions/discourse/services/npn-writing-box";

const STORY = "textarea#npn-field-story";
const PLACE = "textarea#npn-field-place";
const NOTE = ".npn-field__plain-editor-note";

class Form {
  @tracked open = true;
  @tracked storyShown = true;
  @tracked placeShown = true;
  @tracked story = "The reeds *glow*.";

  updateStory = (event) => (this.story = event.target.value);
}

// Discourse loads the code of its rich editor on demand, and shows no box when
// that code is lost.
module("Integration | Component | npn-field plain box", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    const mode = USER_OPTION_COMPOSITION_MODES.rich;
    this.currentUser.set("user_option.composition_mode", mode);

    // The code's file, which each test lets come or go missing.
    this.asked = [];
    sinon
      .stub(NpnWritingBox.prototype, "loadRichEditor")
      .callsFake(() => {
        const file = Promise.withResolvers();
        this.asked.push(file);
        return file.promise;
      });
    this.lose = () => {
      this.asked.at(-1).reject(new TypeError("Importing a module failed."));
      return settled();
    };
  });

  async function renderForm() {
    const form = new Form();
    const ignore = () => {};
    await render(
      <template>
        {{#if form.open}}
          {{#if form.storyShown}}
            <NpnField
              @fieldId="npn-field-story"
              @label="Story"
              @value={{form.story}}
              @onChange={{form.updateStory}}
            />
          {{/if}}
          {{#if form.placeShown}}
            <NpnField
              @fieldId="npn-field-place"
              @label="Place"
              @value=""
              @onChange={{ignore}}
            />
          {{/if}}
        {{/if}}
      </template>
    );
    return form;
  }

  test("every field gets one, and one line says so", async function (assert) {
    const form = await renderForm();
    assert.dom(".d-editor").doesNotExist("the fields wait for the code");
    assert.dom(NOTE).doesNotExist();

    await this.lose();
    assert.dom(STORY).hasValue("The reeds *glow*.");
    assert.dom(PLACE).exists();
    assert.dom(".composer-toggle-switch").doesNotExist();
    assert.dom(NOTE).exists({ count: 1 });
    assert.dom(`[role=status] ${NOTE}`).exists();
    assert.strictEqual(this.asked.length, 1, "the code is asked for once");
    assert.true(this.currentUser.useRichEditor, "their choice stays");

    await fillIn(STORY, "The reeds *glow* at dusk.");
    assert.strictEqual(form.story, "The reeds *glow* at dusk.");
  });

  test("a field that is opened later gets the same", async function (assert) {
    const form = await renderForm();
    form.placeShown = false;
    await this.lose();

    form.placeShown = true;
    await settled();
    assert.dom(PLACE).exists();
    assert.strictEqual(this.asked.length, 1);
    assert.dom(NOTE).exists({ count: 1 });

    form.storyShown = false;
    await settled();
    assert.dom(NOTE).exists({ count: 1 }, "the line moves to the next field");
  });

  test("the next form asks again", async function (assert) {
    const form = await renderForm();
    await this.lose();

    form.open = false;
    await settled();
    form.open = true;
    await settled();
    assert.strictEqual(this.asked.length, 2);
    assert.dom(".d-editor").doesNotExist();

    this.asked.at(-1).resolve();
    await settled();
    assert.dom(".ProseMirror").exists({ count: 2 });
    assert.dom(NOTE).doesNotExist();
  });

  test("a member who prefers the plain box doesn't wait", async function (assert) {
    const mode = USER_OPTION_COMPOSITION_MODES.markdown;
    this.currentUser.set("user_option.composition_mode", mode);
    await renderForm();

    assert.dom(STORY).exists();
    assert.dom(".composer-toggle-switch").exists();
    assert.dom(NOTE).doesNotExist();
    assert.strictEqual(this.asked.length, 0);
  });
});
