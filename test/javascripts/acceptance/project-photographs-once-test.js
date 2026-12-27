import { click, find, visit, waitFor } from "@ember/test-helpers";
import { test } from "qunit";
import { cloneJSON } from "discourse/lib/object";
import topicFixtures from "discourse/tests/fixtures/topic";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";

const PICTURE = "/images/d-logo-sketch.png";

function photograph(name) {
  return `<div class="lightbox-wrapper"><a class="lightbox" id="${name}" href="${PICTURE}" data-target-width="690" data-target-height="460"><img src="${PICTURE}" width="69" height="46"><div class="meta"><span class="informations">690×460</span></div></a></div>`;
}

const HIDDEN = {
  "the overview": "npn-project-overview-grid",
  "the drawn wall": "npn-project-hang",
};

for (const [what, className] of Object.entries(HIDDEN)) {
  acceptance(
    `NPN Submissions | A project with ${what} hidden`,
    function (needs) {
      needs.settings({ npn_submissions_enabled: true });
      needs.pretender((server, helper) => {
        const answer = () => {
          const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
          const image = { url: PICTURE, width: 690, height: 460 };
          topic.npn_project_images = {
            originals: [
              { ...image, number: "1" },
              { ...image, number: "2" },
            ],
            alternates: [],
          };
          topic.post_stream.posts[0].cooked = `<h3>Project Overview</h3><div class="${className}">${photograph("small-1")}${photograph("small-2")}</div><h3>Image 1</h3>${photograph("image-1")}<h3>Image 2</h3>${photograph("image-2")}`;
          return helper.response(topic);
        };
        server.get("/t/280.json", answer);
        server.get("/t/280/:post.json", answer);
      });

      test("goes through each photograph once", async function (assert) {
        await visit("/t/internationalization-localization/280");
        assert.dom("#post_1 .npn-exhibition-mount").exists();
        assert
          .dom(`#post_1 .${className}`)
          .hasClass("npn-replaced-by-exhibition");

        await click("#image-1");
        await waitFor(".pswp--open");
        assert.dom(".pswp__custom-counter").hasText("1 / 2");

        await click(find(".pswp__button--close"));
      });
    }
  );
}
