import { module, test } from "qunit";
import { completeLink } from "discourse/plugins/discourse-npn-submissions/discourse/lib/npn-complete-link";

module("Unit | Lib | npn-complete-link", function () {
  test("adds https:// to an address typed without it", function (assert) {
    [
      ["example.com", "https://example.com"],
      [
        " www.example.com/reeds?page=2 ",
        "https://www.example.com/reeds?page=2",
      ],
      ["example.com:8080/reeds", "https://example.com:8080/reeds"],
      ["//example.com/reeds", "https://example.com/reeds"],
      ["fotografía.example/juncos", "https://fotografía.example/juncos"],
    ].forEach(([typed, link]) =>
      assert.strictEqual(completeLink(typed), link, typed)
    );
  });

  test("leaves an address that has its own beginning", function (assert) {
    [
      "https://example.com/reeds",
      "http://example.com",
      "HTTPS://example.com",
      "ftp://example.com/reeds",
      "mailto:willow@example.com",
    ].forEach((link) => assert.strictEqual(completeLink(link), link));
  });

  test("leaves what isn't an address", function (assert) {
    [
      "",
      "coming soon",
      "Soon...",
      "e.g",
      "localhost",
      "willow@example.com",
    ].forEach((typed) => assert.strictEqual(completeLink(typed), typed));
    assert.strictEqual(completeLink(null), "");
  });
});
