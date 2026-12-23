import {
  click,
  triggerEvent,
  visit,
  waitFor,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import { getOwnerWithFallback } from "discourse/lib/get-owner";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const MB = 1024 * 1024;
const FILE_INPUT = ".npn-upload-zone input[type='file']";
const WARNING = ".npn-large-image-warning";
const ROW = ".npn-image-form__image-row";

// A real one-pixel PNG with padding after it, so it can be any size.
const PIXEL = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGOo6FkAAAMkAaWqdVhVAAAAAElFTkSuQmCC"
  ),
  (c) => c.charCodeAt(0)
);

function photo(size, name = "heron.png") {
  return new File([PIXEL, new Uint8Array(size - PIXEL.length)], name, {
    type: "image/png",
  });
}

// What a screen reader was told about photographs over the limit.
function announcements() {
  return getOwnerWithFallback()
    .lookup("service:a11y")
    .announcementHistory.filter(({ text }) => text.includes("over 3 MB"));
}

// NPN 3.0's colors, light and dark: the page, the text on it, and its accent.
const NPN_COLORS = {
  light: ["#fafafa", "#2f2e2c", "#6f7f73", "#535f56"],
  dark: ["#2b2f2d", "#e3e4e1", "#6f7f74", "#8b9a8f"],
};

function luminance(color) {
  const [r, g, b] = color
    .match(/[\d.]+/g)
    .map((c) => c / 255)
    .map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(one, other) {
  const [light, dark] = [luminance(one), luminance(other)].sort(
    (a, b) => b - a
  );
  return (light + 0.05) / (dark + 0.05);
}

// The colour profile check reads the file first, which the test helpers don't
// wait for, so wait for the photograph itself.
async function choose(size) {
  await triggerEvent(FILE_INPUT, "change", { files: [photo(size)] });
  await waitFor(ROW);
}

// Discourse shrinks a photograph over its size limit while it handles the
// upload and answers with the smaller size, so the form has to go by the
// member's own file. It once went by the answer, and the warning never showed.
acceptance("NPN Submissions | Large photograph warning", function (needs) {
  let holdUpload, finishUpload;

  needs.user({ can_npn_submit: true });
  needs.settings({
    npn_submissions_enabled: true,
    npn_submissions_new_image_form_enabled: true,
    npn_submissions_ai_tag_suggestions_enabled: false,
    npn_submissions_downsample_threshold_mb: 3,
    npn_submissions_export_guide_url: "/t/export-guide/1",
  });

  needs.pretender((server, helper) => {
    server.get("/npn-submissions/drafts", () =>
      helper.response({ drafts: [] })
    );
    server.post("/npn-submissions/drafts", () =>
      helper.response({ draft: { id: 1 } })
    );
    server.put("/npn-submissions/drafts/:id", () =>
      helper.response({ draft: { id: 1 } })
    );
    server.get("/npn-submissions/daily-limit", () =>
      helper.response({ limit_reached: false })
    );
    server.get("/npn-submissions/weekly-challenge", () =>
      helper.response({ challenge: null, between_challenges: false })
    );
    server.get("/npn-submissions/descriptive-tags", () =>
      helper.response({ constrained: false, tags: [] })
    );
    server.post("/uploads.json", () => {
      const response = helper.response({
        id: 42,
        url: "/images/discourse-logo-sketch-small.png",
        original_filename: "heron.png",
        filesize: 0.2 * MB,
        width: 1400,
        height: 935,
      });
      return holdUpload
        ? new Promise((resolve) => {
            finishUpload = () => resolve(response);
          })
        : response;
    });
  });

  needs.hooks.beforeEach(() => {
    holdUpload = false;
    finishUpload = null;
  });

  for (const [form, url] of [
    ["the photo form", "/submit?type=image&form=new"],
    ["the classic image form", "/submit?type=image&form=classic"],
    ["the Weekly Challenge", "/submit?type=weekly_challenge"],
    ["the New Members Area", "/submit?type=new_member_image"],
    ["an introduction", "/submit?type=introduction"],
  ]) {
    test(`${form} warns about a photograph over the limit`, async function (assert) {
      await visit(url);
      await choose(3 * MB + 1);

      assert.dom(ROW).exists("the upload went ahead");
      assert.dom(WARNING).exists({ count: 1 });
      assert
        .dom(WARNING)
        .includesText("over 3 MB")
        .includesText("2000px")
        .includesText("remove this one and add the new one");
      assert.dom(`${ROW} .d-icon-trash-can`).exists("and it can be removed");
      assert
        .dom(`${WARNING} a`)
        .hasAttribute("href", "/t/export-guide/1", "it links the guide");
    });
  }

  test("a project warns beside each large image", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:first-child");
    await choose(3 * MB + 1);

    assert.dom(`${ROW} ${WARNING}`).exists({ count: 1 });
  });

  for (const [scheme, colors] of Object.entries(NPN_COLORS)) {
    test(`the warning stands out in NPN's ${scheme} colors`, async function (assert) {
      await visit("/submit?type=image&form=new");
      await choose(3 * MB + 1);

      const page = document.querySelector("#ember-testing");
      const names = ["secondary", "primary", "tertiary", "tertiary-hover"];
      names.forEach((name, i) =>
        page.style.setProperty(`--${name}`, colors[i])
      );
      page.style.backgroundColor = "var(--secondary)";

      try {
        const color = (selector, property) =>
          getComputedStyle(document.querySelector(selector))[property];
        const box = color(WARNING, "backgroundColor");

        assert.true(
          contrast(box, color("#ember-testing", "backgroundColor")) >= 3,
          "the box stands out from the page"
        );
        for (const part of ["strong", "p", "a", ".d-icon"]) {
          assert.true(
            contrast(box, color(`${WARNING} ${part}`, "color")) >= 4.5,
            `${part} is easy to read on it`
          );
        }
      } finally {
        page.removeAttribute("style");
      }
    });
  }

  test("the warning shows while the photograph is still uploading", async function (assert) {
    holdUpload = true;
    await visit("/submit?type=image&form=new");

    // Not awaited: the upload is held open, so the page wouldn't settle.
    const changed = triggerEvent(FILE_INPUT, "change", {
      files: [photo(3 * MB + 1)],
    });
    try {
      await waitUntil(() => finishUpload);
      assert.dom(".npn-upload-zone").hasClass("is-busy");
      assert.dom(WARNING).exists({ count: 1 });
    } finally {
      finishUpload?.();
      await changed;
    }
    await waitFor(ROW);
    assert.dom(`${ROW} ${WARNING}`).exists("it stays beside the photograph");
    assert.dom(WARNING).exists({ count: 1 });
  });

  test("a photograph at the limit gets no warning", async function (assert) {
    await visit("/submit?type=image&form=new");
    await choose(3 * MB);

    assert.dom(ROW).exists();
    assert.dom(WARNING).doesNotExist();
    assert.strictEqual(announcements().length, 0);
  });

  test("a screen reader hears the warning once", async function (assert) {
    await visit("/submit?type=image&form=new");
    await choose(3 * MB + 1);

    const [heard, ...more] = announcements();
    assert.strictEqual(heard.type, "polite", "it interrupts nothing");
    assert.true(heard.text.startsWith("heron.png: This photograph is over"));
    assert.true(heard.text.includes("You can still post it"));
    assert.strictEqual(more.length, 0, "not again beside the photograph");
  });

  test("a screen reader hears which photographs of a batch are large", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:first-child");
    await triggerEvent(FILE_INPUT, "change", {
      files: [
        photo(3 * MB + 1, "heron.png"),
        photo(MB, "reeds.png"),
        photo(4 * MB, "frost.png"),
      ],
    });
    await waitFor(ROW);

    const [heard, ...more] = announcements();
    assert.true(heard.text.includes("heron.png: This photograph is over"));
    assert.true(heard.text.includes("frost.png: This photograph is over"));
    assert.false(heard.text.includes("reeds.png"));
    assert.strictEqual(more.length, 0);
  });

  test("a project's representative image is announced too", async function (assert) {
    await visit("/submit?type=project");
    await click("#npn-project-method .npn-card:nth-child(2)");
    await triggerEvent(
      "#npn-project-representative-image input[type='file']",
      "change",
      { files: [photo(3 * MB + 1)] }
    );
    await waitFor(`${ROW} ${WARNING}`);

    assert.strictEqual(announcements().length, 1);
  });

  test("removing the photograph removes the warning", async function (assert) {
    await visit("/submit?type=image&form=new");
    await choose(3 * MB + 1);
    await click(".npn-image-form__remove");

    assert.dom(WARNING).doesNotExist();
  });
});
