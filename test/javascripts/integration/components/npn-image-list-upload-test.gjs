import { tracked } from "@glimmer/tracking";
import { render, settled, triggerEvent } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnImageList from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-image-list";

// A real one-pixel PNG, so the browser can draw the thumbnail.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(name = "heron.png") {
  return new File([PIXEL], name, { type: "image/png" });
}

// What the parent form does: it owns the images and the `uploading` flag, and
// uploads one file at a time. Each upload waits until the test lets it finish.
class Form {
  @tracked images = [];
  @tracked uploading = false;
  finish = null;

  setImages = (next) => (this.images = next);

  uploadFile = async (file) => {
    this.uploading = true;
    try {
      await new Promise((resolve) => (this.finish = resolve));
      return {
        id: file.name.length,
        url: "/images/discourse-logo-sketch-small.png",
        original_filename: file.name,
        filesize: 1000,
      };
    } finally {
      this.uploading = false;
    }
  };
}

module("Integration | Component | npn-image-list upload", function (hooks) {
  setupRenderingTest(hooks);

  test("the drop zone stays in place and shows the photograph on its way", async function (assert) {
    const form = new Form();

    await render(
      <template>
        <NpnImageList
          @images={{form.images}}
          @onChange={{form.setImages}}
          @uploadFile={{form.uploadFile}}
          @uploading={{form.uploading}}
          @maxImages={{1}}
          @uploadLabel="Drop your photograph here, or click to browse"
        />
      </template>
    );

    await triggerEvent(".npn-upload-zone input[type='file']", "change", {
      files: [photo("heron.png")],
    });

    // Before: the zone vanished for a one-line "Uploading…", and the page
    // jumped up under the pointer.
    assert
      .dom(".npn-upload-zone")
      .exists("the zone is still there while the photograph uploads");
    assert.dom(".npn-upload-zone").hasClass("is-busy");
    assert.dom(".npn-upload-zone__label").hasText("Uploading heron.png…");
    assert.dom(".npn-upload-zone__preview").exists();
    assert
      .dom(".npn-image-form__uploading")
      .doesNotExist("no second, smaller uploading line");

    form.finish();
    await settled();

    assert
      .dom(".npn-image-form__image-row img")
      .hasAttribute("alt", "heron.png", "the uploaded photograph shows");
    assert
      .dom(".npn-upload-zone")
      .doesNotExist("with one photograph allowed, the zone is done");
  });

  test("an upload started elsewhere in the form still hides the zone", async function (assert) {
    const form = new Form();
    form.uploading = true;

    await render(
      <template>
        <NpnImageList
          @images={{form.images}}
          @onChange={{form.setImages}}
          @uploadFile={{form.uploadFile}}
          @uploading={{form.uploading}}
          @maxImages={{1}}
          @uploadLabel="Drop your photograph here, or click to browse"
        />
      </template>
    );

    assert.dom(".npn-upload-zone").doesNotExist();
    assert.dom(".npn-image-form__uploading").exists();
  });
});
