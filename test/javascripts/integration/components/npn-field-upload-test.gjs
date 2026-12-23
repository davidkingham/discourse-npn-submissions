import { tracked } from "@glimmer/tracking";
import { getOwner } from "@ember/owner";
import {
  click,
  render,
  settled,
  triggerEvent,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import sinon from "sinon";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import NpnField from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-field";

class State {
  @tracked value = "";
}

const BOX = ".npn-field__editor-wrap";

module("Integration | Component | npn-field upload", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    this.siteSettings.rich_editor = true;
    this.alert = sinon.stub(getOwner(this).lookup("service:dialog"), "alert");
    // The rich editor asks for the address behind upload://.
    pretender.post("/uploads/lookup-urls", () => response([]));
  });

  async function renderField(mode, value = "") {
    const state = new State();
    state.value = value;
    const onChange = (event) => (state.value = event.target.value);

    await render(
      <template>
        <NpnField
          @fieldId="npn-field-upload"
          @label="Story"
          @value={{state.value}}
          @onChange={{onChange}}
        />
      </template>
    );
    if (mode === "rich") {
      await click(".composer-toggle-switch");
      await waitFor(`${BOX} .ProseMirror`);
      document.querySelector(`${BOX} .ProseMirror`).focus();
      await settled();
    }
    return state;
  }

  async function chooseImage() {
    await triggerEvent(".npn-field__upload-input", "change", {
      files: [new File(["x"], "heron.png", { type: "image/png" })],
    });
  }

  for (const mode of ["markdown", "rich"]) {
    for (const value of ["", "Frost on the reeds"]) {
      const box = `${value ? "a filled" : "an empty"} ${mode} box`;

      test(`a dropped connection says so and leaves no trace in ${box}`, async function (assert) {
        pretender.post("/uploads.json", (request) => {
          setTimeout(() => request.onerror(new Event("error")));
          return new Promise(() => {});
        });
        const state = await renderField(mode, value);

        await chooseImage();
        await waitUntil(() => this.alert.called, { timeout: 2000 });
        await settled();

        assert.true(
          this.alert.firstCall.args[0].includes("The connection dropped"),
          "the member is told"
        );
        assert.strictEqual(
          state.value.trim(),
          value,
          "the writing is as it was"
        );
      });
    }

    test(`an uploaded image lands in the ${mode} box`, async function (assert) {
      pretender.post("/uploads.json", () =>
        response({
          url: "/images/discourse-logo-sketch-small.png",
          short_url: "upload://heron.png",
          original_filename: "heron.png",
          width: 300,
          height: 200,
        })
      );
      const state = await renderField(mode);

      await chooseImage();
      await waitUntil(() => state.value.includes("upload://"), {
        timeout: 2000,
      });

      assert.strictEqual(
        state.value.trim(),
        "![heron.png|300x200](upload://heron.png)"
      );
    });
  }
});
