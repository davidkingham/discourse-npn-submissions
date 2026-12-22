import Component from "@glimmer/component";
import { service } from "@ember/service";

// Rendered while a submission form is on the page. Discourse's one-letter
// shortcuts work whenever the keyboard isn't in a box ("u" goes back, "g h"
// goes home), so a member who pressed a card and then typed was thrown out of
// the form. Escape, Tab and the editors' own shortcuts are handled elsewhere
// and keep working.
export default class NpnPauseShortcuts extends Component {
  @service keyboardShortcuts;

  constructor() {
    super(...arguments);
    this.keyboardShortcuts.pause();
  }

  willDestroy() {
    super.willDestroy(...arguments);
    this.keyboardShortcuts.unpause();
  }
}
