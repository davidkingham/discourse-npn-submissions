import {
  click,
  fillIn,
  settled,
  triggerEvent,
  visit,
  waitUntil,
} from "@ember/test-helpers";
import { test } from "qunit";
import sinon from "sinon";
import User from "discourse/models/user";
import { acceptance } from "discourse/tests/helpers/qunit-helpers";
import { i18n } from "discourse-i18n";

// What Save on Setup tells the member, and what the rest of the page knows
// afterwards. The location box comes from discourse-npn-locations.

const SAVE = ".npn-image-form__actions .btn";
const STATUS = ".npn-setup-form [role='status']";
const LOCATION = ".npn-setup-form__location-field";
const PLACE = `${LOCATION} input`;
const MATCH = `${LOCATION} .location-selector-inline__result`;
const HERE = `${LOCATION} .location-current-btn`;
const PROBLEM = `${LOCATION} [role='alert']`;
const DIALOG = ".dialog-body";
const CLOSE_DIALOG = ".dialog-footer .btn-primary";

const LETTER_AVATAR = "/letter_avatar/eviltrout/{size}/abc.png";
const PHOTO = "/images/discourse-logo-sketch-small.png";
const LONDON = {
  lat: "51.5",
  lon: "-0.1",
  address: "London, United Kingdom",
  city: "London",
  country: "United Kingdom",
};
const MOAB = {
  address: "Moab, Utah, United States",
  city: "Moab",
  state: "Utah",
  country: "United States",
  countrycode: "US",
};
const PARK = {
  ...MOAB,
  lat: 38.51,
  lon: -109.51,
  address: "Example Park, Moab, Utah 84532, United States",
  postalcode: "84532",
};

acceptance("NPN Submissions | Setup | Save", function (needs) {
  const forum = {};

  needs.user({
    username: "eviltrout",
    id: 19,
    avatar_template: LETTER_AVATAR,
    geo_location: null,
  });
  needs.settings({
    npn_submissions_enabled: true,
    location_enabled: true,
    location_geocoding_debounce: 0,
  });
  needs.hooks.beforeEach(() => {
    forum.drop = null;
    forum.lose = null;
    forum.slow = false;
    forum.place = LONDON;
    forum.towns = [{ ...MOAB, lat: 38.57, lon: -109.55 }];
    forum.saves = [];
    forum.picks = 0;
  });
  needs.pretender((server, helper) => {
    const lost = (request) => {
      // What the browser does when the connection drops.
      forum.drop = () => request.onerror(new Event("error"));
      if (!forum.slow) {
        setTimeout(forum.drop);
      }
      return new Promise(() => {});
    };
    server.get("/u/eviltrout.json", () =>
      helper.response({
        user: {
          id: 19,
          username: "eviltrout",
          can_edit: true,
          bio_raw: "Hello there",
          website: "https://eviltrout.com",
          avatar_template: LETTER_AVATAR,
          user_option: {},
          custom_fields: {},
          geo_location: forum.place,
        },
      })
    );
    server.get("/locations/search", (request) => {
      const town = request.queryParams["request[query]"] === MOAB.address;
      if (town && !forum.towns) {
        // What the forum answers when the map service is down.
        return helper.response({ failed: "FAILED", message: "Try later" });
      }
      return helper.response({
        locations: town ? forum.towns : [PARK],
        provider: "mapbox",
      });
    });
    server.post("/uploads.json", () => helper.response({ id: 7, url: PHOTO }));
    server.put("/u/eviltrout/preferences/avatar/pick", (request) => {
      if (forum.lose === "photo") {
        return lost(request);
      }
      forum.picks++;
      return helper.response({ success: "OK" });
    });
    server.put("/u/eviltrout.json", (request) => {
      if (forum.lose === "words") {
        return lost(request);
      }
      forum.saves.push(new URLSearchParams(request.requestBody));
      return helper.response({ success: "OK", user: {} });
    });
  });

  async function pickPhoto() {
    const file = new File(["photo"], "me.png", { type: "image/png" });
    await triggerEvent(".npn-setup-form input[type='file']", "change", {
      files: [file],
    });
  }

  test("the place is known to the rest of the page", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, LONDON.address);
    await click(SAVE);
    assert.deepEqual(User.current().get("geo_location"), LONDON);

    await fillIn(PLACE, "");
    await click(SAVE);
    assert.strictEqual(forum.saves[1].get("custom_fields[geo_location]"), "");
    assert.strictEqual(User.current().get("geo_location"), null);
    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
  });

  test("a place that isn't touched isn't sent", async function (assert) {
    forum.place = null;
    await visit("/setup");
    User.current().set("geo_location", LONDON); // The location prompt does this.
    await click(SAVE);
    assert.false(forum.saves[0].has("custom_fields[geo_location]"));
    assert.strictEqual(User.current().get("geo_location"), LONDON);
  });

  test("the photo is known to the rest of the page", async function (assert) {
    await visit("/setup");
    await pickPhoto();
    assert.strictEqual(User.current().avatar_template, LETTER_AVATAR);

    await click(SAVE);
    assert.strictEqual(User.current().avatar_template, PHOTO);
    assert.dom(".npn-setup-form__avatar-thumb img").hasAttribute("src", PHOTO);
    assert
      .dom(".npn-setup-form__avatar-field .btn-flat")
      .doesNotExist("a saved photo can't be taken out of the form");
  });

  test("a place that isn't picked is never called saved", async function (assert) {
    await visit("/setup");
    await fillIn("#npn-setup-website", "https://example.com");
    await fillIn(PLACE, "Moab");
    assert.dom(PROBLEM).doesNotExist("not while it's being typed");

    await click(SAVE);
    assert
      .dom(PROBLEM)
      .hasText(i18n("npn_submissions.setup.fields.location.not_picked"));
    assert.dom(STATUS).hasText("");
    assert.dom(PLACE).hasValue("Moab").isFocused();
    assert.strictEqual(forum.saves[0].get("website"), "https://example.com");
    assert.false(
      forum.saves[0].has("custom_fields[geo_location]"),
      "the place saved before stays as it is"
    );
    assert.strictEqual(User.current().get("geo_location"), null);

    await fillIn(PLACE, LONDON.address);
    assert.dom(PROBLEM).doesNotExist();
    await click(SAVE);
    assert.dom(PROBLEM).doesNotExist();
    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
  });

  test("a picked place is saved as its town", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, "Example Park");
    await click(MATCH);
    assert.dom(PLACE).hasValue(MOAB.address);

    await click(SAVE);
    const town = { ...MOAB, lat: 38.57, lon: -109.55 };
    assert.deepEqual(
      JSON.parse(forum.saves[0].get("custom_fields[geo_location]")),
      town
    );
    assert.deepEqual(User.current().get("geo_location"), town);
    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
  });

  test("the current location is saved as its town", async function (assert) {
    sinon
      .stub(navigator.geolocation, "getCurrentPosition")
      .callsFake((found) =>
        found({ coords: { latitude: PARK.lat, longitude: PARK.lon } })
      );
    await visit("/setup");
    await click(HERE);
    assert.dom(PLACE).hasValue(MOAB.address);

    await click(SAVE);
    const saved = JSON.parse(forum.saves[0].get("custom_fields[geo_location]"));
    assert.deepEqual([saved.lat, saved.lon], [38.57, -109.55]);
    assert.strictEqual(saved.address, MOAB.address);
  });

  test("a match that is picked twice is still saved as its town", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, "Example Park");
    const match = document.querySelector(MATCH);
    match.click();
    match.click();
    await settled();
    assert.dom(PLACE).hasValue(MOAB.address);

    await click(SAVE);
    assert.deepEqual(
      JSON.parse(forum.saves[0].get("custom_fields[geo_location]")),
      { ...MOAB, lat: 38.57, lon: -109.55 }
    );
  });

  test("Save looks a place up again when its town wasn't found", async function (assert) {
    forum.towns = null;
    await visit("/setup");
    await fillIn(PLACE, "Example Park");
    await click(MATCH);
    await click(SAVE);
    assert
      .dom(PROBLEM)
      .hasText(i18n("npn_submissions.setup.fields.location.not_found"));
    assert.dom(STATUS).hasText("");
    assert.dom(PLACE).hasValue(MOAB.address);
    assert.false(forum.saves[0].has("custom_fields[geo_location]"));

    forum.towns = [{ ...MOAB, lat: 38.57, lon: -109.55 }];
    await click(SAVE);
    assert.dom(PROBLEM).doesNotExist();
    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
    assert.strictEqual(
      JSON.parse(forum.saves[1].get("custom_fields[geo_location]")).address,
      MOAB.address
    );
  });

  test("a place that was saved elsewhere on the page stays", async function (assert) {
    forum.place = null;
    await visit("/setup");
    await fillIn(PLACE, "Moab");
    await fillIn(PLACE, "");
    User.current().set("geo_location", LONDON); // The location prompt does this.
    await click(SAVE);
    assert.false(forum.saves[0].has("custom_fields[geo_location]"));
    assert.strictEqual(User.current().get("geo_location"), LONDON);
    assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
  });

  test("a place that is cleared during Save is cleared by the next one", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, "Example Park");
    await click(MATCH);
    document.querySelector(SAVE).click();
    await waitUntil(() => document.querySelector(SAVE).disabled);
    const box = document.querySelector(PLACE);
    box.value = "";
    box.dispatchEvent(new Event("input", { bubbles: true }));
    await settled();

    await click(SAVE);
    assert.strictEqual(
      forum.saves.at(-1).get("custom_fields[geo_location]"),
      ""
    );
  });

  test("a saved place isn't sent again", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, "Example Park");
    await click(MATCH);
    await click(SAVE);
    assert.true(forum.saves[0].has("custom_fields[geo_location]"));

    await click(SAVE);
    assert.false(forum.saves[1].has("custom_fields[geo_location]"));
  });

  test("a place that was saved elsewhere after Save stays", async function (assert) {
    await visit("/setup");
    await fillIn(PLACE, "");
    await click(SAVE);
    assert.strictEqual(forum.saves[0].get("custom_fields[geo_location]"), "");

    User.current().set("geo_location", LONDON); // The location prompt does this.
    await click(SAVE);
    assert.false(forum.saves[1].has("custom_fields[geo_location]"));
  });

  test("says nothing to someone who has left", async function (assert) {
    await visit("/setup");
    forum.lose = "words";
    forum.slow = true;
    click(SAVE);
    await waitUntil(() => forum.drop);
    const left = visit("/about");
    await waitUntil(() => !document.querySelector(".npn-setup-form"));
    forum.drop();
    await left;
    assert.dom(DIALOG).doesNotExist();
  });

  for (const lose of ["photo", "words"]) {
    test(`Save can be pressed again after the ${lose} got lost on the way`, async function (assert) {
      await visit("/setup");
      await pickPhoto();
      await fillIn("#npn-setup-website", "https://example.com");
      forum.lose = lose;
      await click(SAVE);

      assert.dom(DIALOG).hasText(i18n("npn_submissions.setup.connection_lost"));
      await click(CLOSE_DIALOG);
      assert.dom(SAVE).isEnabled();
      assert.dom(STATUS).hasText("");
      assert.dom("#npn-setup-website").hasValue("https://example.com");

      forum.lose = null;
      await click(SAVE);
      assert.dom(STATUS).hasText(i18n("npn_submissions.setup.saved"));
      assert.strictEqual(forum.saves[0].get("website"), "https://example.com");
      assert.strictEqual(forum.picks, 1, "the photo is saved once");
    });
  }
});
