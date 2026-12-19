import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import DButton from "discourse/ui-kit/d-button";
import dDiscourseTag from "discourse/ui-kit/helpers/d-discourse-tag";
import { i18n } from "discourse-i18n";

// AI tag suggestions under the tag picker in both image forms. Nothing is
// sent to the model until the member taps "Suggest tags", and nothing is
// applied until they tap a suggestion. Renders nothing when there is no
// photograph yet or the feature is off.
//
// @canAsk       show the "Suggest tags" button (a photograph not yet asked about)
// @onAsk        () => void, sends the main photograph for suggestions
// @loading      true while the photograph is being looked at
// @empty        true when the model answered with no tags
// @suggestions  tag names not yet applied
// @onAdd        (name) => void
// @onAddAll     () => void
export default class NpnTagSuggestions extends Component {
  get showSuggestions() {
    return !this.args.loading && this.args.suggestions?.length > 0;
  }

  get showAddAll() {
    return this.showSuggestions && this.args.suggestions.length > 1;
  }

  <template>
    {{#if @canAsk}}
      <div class="npn-tag-suggestions npn-tag-suggestions--ask">
        <DButton
          @action={{@onAsk}}
          @label="npn_submissions.form.tag_suggestions.ask"
          class="btn-default btn-small npn-tag-suggestions__ask"
        />
        <span class="npn-tag-suggestions__help">
          {{i18n "npn_submissions.form.tag_suggestions.ask_help"}}
        </span>
      </div>
    {{else if @loading}}
      <div class="npn-tag-suggestions" aria-live="polite">
        <span class="npn-tag-suggestions__label is-loading">
          {{i18n "npn_submissions.form.tag_suggestions.loading"}}
        </span>
      </div>
    {{else if this.showSuggestions}}
      <div class="npn-tag-suggestions" aria-live="polite">
        <span class="npn-tag-suggestions__label">
          {{i18n "npn_submissions.form.tag_suggestions.label"}}
        </span>
        {{#each @suggestions as |name|}}
          <button
            type="button"
            class="npn-tag-suggestions__tag"
            title={{i18n "npn_submissions.form.tag_suggestions.add" tag=name}}
            {{on "click" (fn @onAdd name)}}
          >+ {{dDiscourseTag name noHref=true}}</button>
        {{/each}}
        {{#if this.showAddAll}}
          <button
            type="button"
            class="btn-transparent npn-tag-suggestions__all"
            {{on "click" @onAddAll}}
          >{{i18n "npn_submissions.form.tag_suggestions.add_all"}}</button>
        {{/if}}
      </div>
    {{else if @empty}}
      <div class="npn-tag-suggestions" aria-live="polite">
        <span class="npn-tag-suggestions__label">
          {{i18n "npn_submissions.form.tag_suggestions.none"}}
        </span>
      </div>
    {{/if}}
  </template>
}
