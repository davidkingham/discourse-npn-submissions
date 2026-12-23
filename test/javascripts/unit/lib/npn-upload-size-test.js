import { module, test } from "qunit";
import {
  isConnectionError,
  isTooLargeError,
  maxUploadBytes,
  popupUploadError,
  refuseOversizedUpload,
  tooLargeMessage,
  withSentSize,
} from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-upload-size";

const siteSettings = { max_attachment_size_kb: 100000 };

function fakeFile(name, size, type) {
  return { name, size, type };
}

function fakeDialog() {
  const alerts = [];
  return { alerts, alert: (message) => alerts.push(message) };
}

module("Unit | NPN Submissions | upload size", function () {
  test("the limit comes from max_attachment_size_kb", function (assert) {
    assert.strictEqual(maxUploadBytes(siteSettings), 100000000);
    assert.strictEqual(maxUploadBytes({ max_attachment_size_kb: 0 }), null);
    assert.strictEqual(maxUploadBytes({}), null);
  });

  test("a PDF over the limit is refused with its size and the limit", function (assert) {
    const dialog = fakeDialog();
    const file = fakeFile("project.pdf", 132111344, "application/pdf");
    assert.true(refuseOversizedUpload(file, { dialog, siteSettings }));
    assert.strictEqual(dialog.alerts.length, 1);
    assert.true(dialog.alerts[0].includes("project.pdf"));
    assert.true(dialog.alerts[0].includes("132 MB"));
    assert.true(dialog.alerts[0].includes("100 MB"));
    assert.true(dialog.alerts[0].includes("PDF"));
  });

  test("a file under the limit goes through", function (assert) {
    const dialog = fakeDialog();
    const file = fakeFile("photo.jpg", 4 * 1000 * 1000, "image/jpeg");
    assert.false(refuseOversizedUpload(file, { dialog, siteSettings }));
    assert.strictEqual(dialog.alerts.length, 0);
  });

  test("no limit set means no check", function (assert) {
    const dialog = fakeDialog();
    const file = fakeFile("big.pdf", 500 * 1000 * 1000, "application/pdf");
    assert.false(
      refuseOversizedUpload(file, { dialog, siteSettings: {} }),
      "the server still decides"
    );
  });

  test("images get the image wording, small sizes keep a decimal", function (assert) {
    const message = tooLargeMessage(
      fakeFile("tiny.png", 2500000, "image/png"),
      { max_attachment_size_kb: 2000 }
    );
    assert.true(message.includes("2.5 MB"));
    assert.true(message.includes("2.0 MB"));
    assert.true(message.includes("JPEG"));
  });

  test("a 413 from the server shows the same plain message", function (assert) {
    const dialog = fakeDialog();
    const file = fakeFile("project.pdf", 132111344, "application/pdf");
    const error = { jqXHR: { status: 413 } };
    assert.true(isTooLargeError(error));
    popupUploadError(error, file, { dialog, siteSettings });
    assert.strictEqual(dialog.alerts.length, 1);
    assert.true(dialog.alerts[0].includes("132 MB"));
    assert.false(isTooLargeError({ jqXHR: { status: 422 } }));
  });

  test("a dropped connection gets its own message", function (assert) {
    const dialog = fakeDialog();
    const file = fakeFile("photo.jpg", 4 * 1000 * 1000, "image/jpeg");
    const error = { jqXHR: { readyState: 0, status: 0 } };
    assert.true(isConnectionError(error));
    popupUploadError(error, file, { dialog, siteSettings });
    assert.strictEqual(dialog.alerts.length, 1);
    assert.true(dialog.alerts[0].includes("connection dropped"));
    assert.false(
      isConnectionError({ jqXHR: { readyState: 4, status: 502 } }),
      "the server answered, so it keeps its own message"
    );
  });

  test("an upload gets the size of the member's own file, if there is one", function (assert) {
    const file = fakeFile("photo.jpg", 4 * 1000 * 1000, "image/jpeg");
    assert.deepEqual(withSentSize({ id: 1 }, file), {
      id: 1,
      sent_filesize: 4 * 1000 * 1000,
    });
    assert.strictEqual(withSentSize(undefined, file), undefined);
  });
});
