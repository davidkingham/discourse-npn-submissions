import { on } from "@ember/modifier";
import { and, not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";

// Enter held down is one press. DButton acts on every repeat of the key.
function pressOnce(event) {
  if (event.repeat && event.key === "Enter") {
    event.preventDefault();
    event.stopImmediatePropagation();
  }
}

// A button that stays on while it does what it was pressed for (`@working`).
// DButton's own `@isLoading` turns it off, and a browser takes the keyboard away
// from a button that is off: the member would be back at the top of the page,
// also after a window that the press opened has closed. So `@action` has to
// ignore a second press while it works.
const NpnWorkingButton = <template>
  <DButton
    @action={{@action}}
    @label={{@label}}
    @isLoading={{@working}}
    disabled={{and @disabled (not @working)}}
    aria-busy={{if @working "true"}}
    {{on "keydown" pressOnce capture=true}}
    ...attributes
  />
</template>;

export default NpnWorkingButton;
