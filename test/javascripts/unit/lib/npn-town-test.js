import { module, test } from "qunit";
import { townOf } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-town";

module("Unit | NPN Submissions | town of a place", function () {
  const MOAB = { city: "Moab", state: "Utah", country: "United States" };

  test("a town, a state or a country stays as it is", function (assert) {
    for (const names of [
      MOAB,
      { state: "Utah", country: "United States" },
      { country: "Namibia" },
    ]) {
      const address = Object.values(names).join(", ");
      const place = { ...names, address, lat: 1, lon: 2 };
      assert.strictEqual(townOf(place), place, address);
    }
  });

  test("any other place gives its town, by name only", function (assert) {
    const place = {
      ...MOAB,
      countrycode: "US",
      lat: 1,
      lon: 2,
      address: "Example Park, Moab, Utah 84532, United States",
      postalcode: "84532",
      boundingbox: ["1", "2", "3", "4"],
      name: "Example Park",
    };
    assert.deepEqual(townOf(place), {
      ...MOAB,
      countrycode: "US",
      address: "Moab, Utah, United States",
    });
  });

  test("a place outside a town gives its state", function (assert) {
    const { address, lat } = townOf({
      state: "Utah",
      country: "United States",
      address: "Example Trail, Utah 84532, United States",
      lat: 1,
      lon: 2,
    });
    assert.strictEqual(address, "Utah, United States");
    assert.strictEqual(lat, undefined);
  });

  test("a place without any of them gives none", function (assert) {
    assert.strictEqual(
      townOf({ address: "Example Reef", lat: 1, lon: 2 }),
      null
    );
  });
});
