import { click, render } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import NpnTagSuggestions from "discourse/plugins/discourse-npn-submissions/discourse/components/npn-tag-suggestions";

// Nothing goes to the AI model until the member taps "Suggest tags", and
// nothing is applied until they tap a suggestion.
module("Integration | Component | npn-tag-suggestions", function (hooks) {
  setupRenderingTest(hooks);

  test("asks only when the member taps the button", async function (assert) {
    let asked = 0;
    const onAsk = () => asked++;
    const noop = () => {};
    const none = [];

    await render(
      <template>
        <NpnTagSuggestions
          @canAsk={{true}}
          @onAsk={{onAsk}}
          @suggestions={{none}}
          @onAdd={{noop}}
          @onAddAll={{noop}}
        />
      </template>
    );

    assert.strictEqual(asked, 0, "nothing is sent on render");
    await click(".npn-tag-suggestions__ask");
    assert.strictEqual(asked, 1);
  });

  test("tapping a suggestion adds that tag", async function (assert) {
    const added = [];
    const onAdd = (name) => added.push(name);
    const suggestions = ["birds", "wildlife"];
    const noop = () => {};

    await render(
      <template>
        <NpnTagSuggestions
          @canAsk={{false}}
          @onAsk={{noop}}
          @suggestions={{suggestions}}
          @onAdd={{onAdd}}
          @onAddAll={{noop}}
        />
      </template>
    );

    assert.dom(".npn-tag-suggestions__ask").doesNotExist();
    assert.dom(".npn-tag-suggestions__tag").exists({ count: 2 });
    await click(".npn-tag-suggestions__tag");
    assert.deepEqual(added, ["birds"]);
  });

  test("says so when there are no ideas", async function (assert) {
    const noop = () => {};
    const none = [];

    await render(
      <template>
        <NpnTagSuggestions
          @canAsk={{false}}
          @onAsk={{noop}}
          @empty={{true}}
          @suggestions={{none}}
          @onAdd={{noop}}
          @onAddAll={{noop}}
        />
      </template>
    );

    assert.dom(".npn-tag-suggestions__label").exists();
  });
});
