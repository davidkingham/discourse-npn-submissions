import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import dDiscourseTag from "discourse/ui-kit/helpers/d-discourse-tag";
import { i18n } from "discourse-i18n";

// Tags a vision model suggested for the member's photograph. Shown under the
// tag picker in both image forms; tapping one applies it. Nothing is applied
// on its own. Renders nothing when there is nothing to suggest.
//
// @suggestions  tag names not yet applied
// @loading      true while the photograph is being looked at
// @onAdd        (name) => void
// @onAddAll     () => void
export default class NpnTagSuggestions extends Component {
  get show() {
    return this.args.loading || this.args.suggestions?.length > 0;
  }

  get showAddAll() {
    return !this.args.loading && this.args.suggestions?.length > 1;
  }

  <template>
    {{#if this.show}}
      <div class="npn-tag-suggestions" aria-live="polite">
        {{#if @loading}}
          <span class="npn-tag-suggestions__label is-loading">
            {{i18n "npn_submissions.form.tag_suggestions.loading"}}
          </span>
        {{else}}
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
        {{/if}}
      </div>
    {{/if}}
  </template>
}
