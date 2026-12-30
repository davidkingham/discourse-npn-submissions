import { tracked } from "@glimmer/tracking";
import { click, render, settled, triggerEvent } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnUploadZone from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-upload-zone";

const LABEL = "Drop your photograph here, or click to browse";
const noop = () => {};

// A real one-pixel PNG, so the browser can draw the thumbnail.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(name = "frosted-reeds.png") {
  return new File([PIXEL], name, { type: "image/png" });
}

// A file drag event the test can look at after the zone handled it.
function fileDrag(type, files = []) {
  const event = new Event(type, { bubbles: true, cancelable: true });
  Object.defineProperty(event, "dataTransfer", {
    value: { types: ["Files"], files, dropEffect: "" },
  });
  return event;
}

function fileInput() {
  return document.querySelector(".npn-upload-zone input[type='file']");
}

class State {
  @tracked busy = false;
  chosen = [];
}

// Clarity counted about 330 dead clicks a month on the critique form's drop
// zone. The zone opens the system file picker, which the page can't show, so
// it has to answer each click itself, and keep answering while the photograph
// uploads.
module("Integration | Component | npn-upload-zone", function (hooks) {
  setupRenderingTest(hooks);

  test("a click on the icon, the words or the space around them reaches the file input", async function (assert) {
    await render(
      <template><NpnUploadZone @label={{LABEL}} @onFiles={{noop}} /></template>
    );

    let clicks = 0;
    fileInput().addEventListener("click", (event) => {
      clicks += 1;
      // Keep the headless browser from trying to open a real picker.
      event.preventDefault();
    });

    await click(".npn-upload-zone .d-icon");
    await click(".npn-upload-zone__label");
    await click(".npn-upload-zone");

    assert.strictEqual(clicks, 3, "every part of the zone opens the picker");
  });

  test("a click answers at once, and the zone settles when the picker closes", async function (assert) {
    await render(
      <template><NpnUploadZone @label={{LABEL}} @onFiles={{noop}} /></template>
    );
    fileInput().addEventListener("click", (event) => event.preventDefault());

    assert.dom(".npn-upload-zone__label").hasText(LABEL);

    await click(".npn-upload-zone");
    assert
      .dom(".npn-upload-zone")
      .hasClass("is-choosing", "the zone lights up as the picker opens");
    assert
      .dom(".npn-upload-zone__label")
      .hasText("Opening your files…", "and says what is happening");

    await triggerEvent(fileInput(), "cancel");
    assert
      .dom(".npn-upload-zone")
      .doesNotHaveClass("is-choosing", "cancelling the picker puts it back");
    assert.dom(".npn-upload-zone__label").hasText(LABEL);
  });

  test("the page getting focus back also settles the zone", async function (assert) {
    await render(
      <template><NpnUploadZone @label={{LABEL}} @onFiles={{noop}} /></template>
    );
    fileInput().addEventListener("click", (event) => event.preventDefault());

    await click(".npn-upload-zone");
    assert.dom(".npn-upload-zone").hasClass("is-choosing");

    window.dispatchEvent(new Event("focus"));
    await new Promise((resolve) => setTimeout(resolve, 3200));
    await settled();

    assert
      .dom(".npn-upload-zone")
      .doesNotHaveClass("is-choosing", "a closed picker without a file");
    assert.dom(".npn-upload-zone__label").hasText(LABEL);
  });

  test("a chosen photograph shows its name and thumbnail while it uploads", async function (assert) {
    const state = new State();
    const onFiles = (files) => {
      state.chosen = files;
      state.busy = true;
    };

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );
    fileInput().addEventListener("click", (event) => event.preventDefault());

    await click(".npn-upload-zone");
    await triggerEvent(fileInput(), "change", { files: [photo()] });

    assert.strictEqual(state.chosen.length, 1, "the file reaches the form");
    assert
      .dom(".npn-upload-zone")
      .doesNotHaveClass("is-choosing", "the picker is closed");
    assert.dom(".npn-upload-zone").hasClass("is-busy");
    assert
      .dom(".npn-upload-zone__label")
      .hasText("Uploading frosted-reeds.png…", "the file's name shows");
    assert
      .dom(".npn-upload-zone__preview")
      .exists("a thumbnail from the file itself shows");
    assert
      .dom(".npn-upload-zone__preview")
      .hasAttribute("src", /^blob:/, "read locally, before the upload ends");
    assert
      .dom(".npn-upload-zone input[type='file']")
      .isDisabled("a second click can't open another picker mid-upload");

    state.busy = false;
    await settled();

    assert.dom(".npn-upload-zone").doesNotHaveClass("is-busy");
    assert.dom(".npn-upload-zone__preview").doesNotExist();
    assert.dom(".npn-upload-zone__label").hasText(LABEL);
    assert.dom(".npn-upload-zone input[type='file']").isNotDisabled();
  });

  test("several files say how many are coming", async function (assert) {
    const state = new State();
    const onFiles = (files) => {
      state.chosen = files;
      state.busy = true;
    };

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @multiple={{true}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(fileInput(), "change", {
      files: [photo("one.png"), photo("two.png"), photo("three.png")],
    });

    assert.strictEqual(state.chosen.length, 3, "all three reach the form");
    assert.dom(".npn-upload-zone__label").hasText("Uploading 3 photographs…");
    assert
      .dom(".npn-upload-zone__preview")
      .doesNotExist("each one shows in the list as it finishes instead");
  });

  test("the count leaves out files the form won't take", async function (assert) {
    const state = new State();
    const onFiles = () => (state.busy = true);

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @multiple={{true}}
          @maxFiles={{1}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(".npn-upload-zone", "drop", {
      dataTransfer: {
        types: ["Files"],
        files: [photo("one.png"), photo("two.png")],
      },
    });

    assert
      .dom(".npn-upload-zone__label")
      .hasText("Uploading one.png…", "one place left, so one photograph");
    assert.dom(".npn-upload-zone__preview").exists();
  });

  test("a single-photo zone names the one photograph it takes", async function (assert) {
    const state = new State();
    const onFiles = () => (state.busy = true);

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(".npn-upload-zone", "drop", {
      dataTransfer: {
        types: ["Files"],
        files: [photo("first.png"), photo("second.png")],
      },
    });

    assert.dom(".npn-upload-zone__label").hasText("Uploading first.png…");
  });

  test("a file dropped mid-upload is refused, not opened by the browser", async function (assert) {
    const state = new State();
    let calls = 0;
    const onFiles = () => {
      calls += 1;
      state.busy = true;
    };

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(fileInput(), "change", { files: [photo()] });
    assert.dom(".npn-upload-zone").hasClass("is-busy");

    const zone = document.querySelector(".npn-upload-zone");
    const over = fileDrag("dragover");
    zone.dispatchEvent(over);
    assert.true(over.defaultPrevented, "the drag is held by the zone");
    assert.strictEqual(over.dataTransfer.dropEffect, "none", "and refused");

    const drop = fileDrag("drop", [photo("second.png")]);
    zone.dispatchEvent(drop);
    assert.true(drop.defaultPrevented, "the browser doesn't open the file");
    assert.strictEqual(calls, 1, "the form isn't handed a second photograph");
  });

  // Chrome drops nothing on a zone that refuses, so the drag has to be enough.
  ["dragover", "drop"].forEach((type) => {
    test(`a second file says that it is too soon, at ${type}`, async function (assert) {
      const state = new State();
      const onFiles = () => (state.busy = true);
      const label = ".npn-upload-zone__label";

      await render(
        <template>
          <NpnUploadZone
            @label={{LABEL}}
            @busy={{state.busy}}
            @onFiles={{onFiles}}
          />
        </template>
      );
      await triggerEvent(fileInput(), "change", { files: [photo()] });
      assert.dom(label).hasText("Uploading frosted-reeds.png…");

      const zone = document.querySelector(".npn-upload-zone");
      zone.dispatchEvent(fileDrag(type, [photo("second.png")]));
      await settled();
      assert
        .dom(label)
        .hasText("Uploading frosted-reeds.png… Please let this finish first.");

      state.busy = false;
      await settled();
      assert.dom(label).hasText(LABEL, "the first one is done");

      await triggerEvent(fileInput(), "change", { files: [photo("fog.png")] });
      assert
        .dom(label)
        .hasText("Uploading fog.png…", "nothing is too soon now");
    });
  });

  test("a zone that waits for another upload says so, too", async function (assert) {
    const state = new State();
    state.busy = true;
    const label = ".npn-upload-zone__label";

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @disabled={{state.busy}}
          @onFiles={{noop}}
        />
      </template>
    );
    document
      .querySelector(".npn-upload-zone")
      .dispatchEvent(fileDrag("dragover"));
    await settled();
    assert.dom(label).hasText("Please let the other upload finish first.");

    state.busy = false;
    await settled();
    state.busy = true;
    await settled();
    assert
      .dom(label)
      .hasText(LABEL, "the next upload starts without the words");
  });

  test("a dropped photograph gets the same feedback", async function (assert) {
    const state = new State();
    const onFiles = (files) => {
      state.chosen = files;
      state.busy = true;
    };

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(".npn-upload-zone", "drop", {
      dataTransfer: { types: ["Files"], files: [photo("dropped.png")] },
    });

    assert.strictEqual(state.chosen[0]?.name, "dropped.png");
    assert.dom(".npn-upload-zone__label").hasText("Uploading dropped.png…");
  });

  test("a file the browser can't draw still shows its name", async function (assert) {
    const state = new State();
    const onFiles = () => (state.busy = true);

    await render(
      <template>
        <NpnUploadZone
          @label={{LABEL}}
          @busy={{state.busy}}
          @onFiles={{onFiles}}
        />
      </template>
    );

    await triggerEvent(fileInput(), "change", {
      files: [photo("from-iphone.heic")],
    });
    assert.dom(".npn-upload-zone__preview").exists();

    // What Chrome does with an iPhone's HEIC photo: it can't draw it. An
    // image's error event doesn't bubble, so it's sent here by hand.
    document
      .querySelector(".npn-upload-zone__preview")
      .dispatchEvent(new Event("error"));
    await settled();

    assert
      .dom(".npn-upload-zone__preview")
      .doesNotExist("the broken thumbnail is dropped");
    assert
      .dom(".npn-upload-zone__label")
      .hasText("Uploading from-iphone.heic…");
  });
});
