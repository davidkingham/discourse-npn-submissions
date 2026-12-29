import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { trustHTML } from "@ember/template";
import { longDate } from "discourse/lib/formatter";
import { escapeExpression } from "discourse/lib/utilities";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

// "Resume a saved draft" at the top of every submission form. It is open when
// the form comes up empty, so a member who left and came back sees at once that
// their work is still there. When the form already holds a draft (carried over
// from the other image form) it stays a slim closed line, as it does once a
// draft has been picked.
//
// Args: @drafts ([{ id, label, updated_at }]), @activeDraftId, @onLoad (resolves to false
// when the draft didn't open), @onDiscard.
export default class NpnDraftList extends Component {
  @service dialog;

  @tracked open = !this.args.activeDraftId;

  // Two versions of one draft have the same name, so those say when.
  get drafts() {
    const names = this.args.drafts.map(({ label }) => label);
    return this.args.drafts.map((draft) => {
      const { label, updated_at } = draft;
      return names.indexOf(label) === names.lastIndexOf(label)
        ? draft
        : { ...draft, label: `${label} (${longDate(new Date(updated_at))})` };
    });
  }

  @action
  toggled(event) {
    this.open = event.target.open;
  }

  @action
  async load(draft) {
    this.open = false;
    this.open = !(await this.args.onLoad(draft));
  }

  @action
  discard(draft) {
    // Older versions of Discourse show a plain string as HTML, newer ones as
    // written. Escaped and marked as HTML, the name reads the same in both.
    this.dialog.deleteConfirm({
      message: trustHTML(
        i18n("npn_submissions.form.drafts.discard_confirm", {
          name: escapeExpression(draft.label),
        })
      ),
      confirmButtonLabel: "npn_submissions.form.drafts.discard",
      didConfirm: () => this.args.onDiscard(draft),
    });
  }

  <template>
    <details
      class="npn-image-form__drafts"
      open={{this.open}}
      {{on "toggle" this.toggled}}
    >
      <summary>
        {{i18n "npn_submissions.form.drafts.summary" count=@drafts.length}}
      </summary>
      <div class="npn-image-form__drafts-body">
        <p class="npn-help">{{i18n "npn_submissions.form.drafts.help"}}</p>
        <ul class="npn-image-form__draft-list">
          {{#each this.drafts key="id" as |draft|}}
            <li class="npn-image-form__draft">
              <DButton
                @translatedLabel={{draft.label}}
                @action={{fn this.load draft}}
                class="btn-default npn-image-form__draft-load"
              />
              <DButton
                @icon="trash-can"
                @action={{fn this.discard draft}}
                @title="npn_submissions.form.drafts.discard"
                class="btn-flat"
              />
            </li>
          {{/each}}
        </ul>
      </div>
    </details>
  </template>
}
