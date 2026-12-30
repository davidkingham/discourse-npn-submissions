import { tracked } from "@glimmer/tracking";
import { getOwner } from "@ember/owner";
import {
  render,
  settled,
  triggerEvent,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import sinon from "sinon";
import { capabilities } from "discourse/services/capabilities";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender, { response } from "discourse/tests/helpers/create-pretender";
import NpnImageList from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-image-list";
import NpnDraftUploads, {
  placeForOne,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-draft-uploads";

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

// What the list needs of the form around it. Each upload waits until the test
// lets it finish.
class Form {
  @tracked images = [];
  @tracked screenshot = null;
  @tracked document = null;
  autosaver = { draft: { key: "a-key" }, draftParams: {} };
  siteSettings = {};
  uploads = new NpnDraftUploads(this, {
    images: {
      draftKey: "images",
      entries: () => this.images,
      change: (next) => (this.images = next),
      max: () => 1,
    },
    screenshot: placeForOne(this, "screenshot", "screenshot_upload_id"),
    document: {
      ...placeForOne(this, "document", "document_upload_id"),
      anyKind: true,
    },
  });
  finish = null;

  setImages = (next) => (this.images = next);

  buildPayload = () => ({});

  scheduleAutosave = () => {};

  constructor() {
    pretender.post("/uploads.json", (request) => {
      const { name } = request.requestBody.get("file");
      return new Promise((resolve) => {
        this.finish = () =>
          resolve(
            response({
              id: name.length,
              url: "/images/discourse-logo-sketch-small.png",
              original_filename: name,
              filesize: 1000,
            })
          );
      });
    });
  }
}

module("Integration | Component | npn-image-list upload", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    this.form = new Form();
  });

  hooks.afterEach(function () {
    this.form.uploads.teardown();
  });

  test("the drop zone stays in place and shows the photograph on its way", async function (assert) {
    const { form } = this;

    await render(
      <template>
        <NpnImageList
          @images={{form.images}}
          @onChange={{form.setImages}}
          @uploads={{form.uploads}}
          @place="images"
          @maxImages={{1}}
          @uploadLabel="Drop your photograph here, or click to browse"
        />
      </template>
    );

    // Not awaited: the upload is held open, so the page wouldn't settle.
    triggerEvent(".npn-upload-zone input[type='file']", "change", {
      files: [photo("heron.png")],
    });
    await waitUntil(() => form.finish);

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
    const { form } = this;
    form.uploads.add("screenshot", [photo("settings.png")]);
    await waitUntil(() => form.finish);

    render(
      <template>
        <NpnImageList
          @images={{form.images}}
          @onChange={{form.setImages}}
          @uploads={{form.uploads}}
          @place="images"
          @maxImages={{1}}
          @uploadLabel="Drop your photograph here, or click to browse"
        />
      </template>
    );
    await waitFor(".npn-image-form__uploading");
    assert.dom(".npn-upload-zone").doesNotExist();

    form.finish();
    await settled();
    assert.strictEqual(form.screenshot.original_filename, "settings.png");
    assert.dom(".npn-upload-zone").exists();
  });

  test("a kind of file NPN can't show is never sent, and the rest of the batch is", async function (assert) {
    const { form } = this;
    form.dialog = getOwner(this).lookup("service:dialog");
    const alert = sinon.stub(form.dialog, "alert");

    const added = form.uploads.add("images", [
      new File(["\0\0\0\x18ftypheic"], "reeds.HEIC"),
      photo("heron.png"),
    ]);
    await waitUntil(() => form.finish);

    assert.true(alert.calledOnce, "the member is told once");
    assert.true(
      alert.firstCall.args[0].includes("NPN can't show HEIC files"),
      "the message names the kind"
    );

    form.finish();
    await added;
    assert.deepEqual(
      form.images.map(({ upload }) => upload.original_filename),
      ["heron.png"]
    );
  });

  test("a JPG that is called HEIC is sent", async function (assert) {
    const { form } = this;
    form.dialog = getOwner(this).lookup("service:dialog");
    const alert = sinon.stub(form.dialog, "alert");

    const added = form.uploads.add("images", [
      new File([Uint8Array.of(0xff, 0xd8, 0xff, 0xe0)], "IMG_1.HEIC"),
    ]);
    await waitUntil(() => form.finish || alert.called);
    form.finish?.();
    await added;

    assert.true(alert.notCalled, "nothing is said");
    assert.strictEqual(form.images.length, 1);
  });

  test("only an iPhone is asked for the kinds NPN shows, so that it makes a JPG", async function (assert) {
    const { form } = this;
    const renderList = () =>
      render(
        <template>
          <NpnImageList
            @images={{form.images}}
            @uploads={{form.uploads}}
            @place="images"
            @maxImages={{1}}
          />
        </template>
      );
    const isIOS = sinon.stub(capabilities, "isIOS");

    isIOS.value(false);
    await renderList();
    assert.dom("input[type=file]").hasAttribute("accept", "image/*");

    isIOS.value(true);
    await renderList();
    assert
      .dom("input[type=file]")
      .hasAttribute("accept", "image/jpeg,image/png,image/gif,image/webp");
  });

  test("a place for other files takes any kind", async function (assert) {
    const { form } = this;

    const added = form.uploads.add("document", [photo("series.pdf")]);
    await waitUntil(() => form.finish);
    form.finish();
    await added;

    assert.strictEqual(form.document.original_filename, "series.pdf");
  });
});
