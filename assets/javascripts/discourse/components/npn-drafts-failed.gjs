import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { i18n } from "discourse-i18n";
import NpnWorkingButton from "./npn-working-button";

// In place of "Resume a saved draft" when the drafts couldn't be loaded, so the
// form doesn't look as if there were none.
//
// Args: @failed, @onRetry (resolves when it's done, also when it failed again).
export default class NpnDraftsFailed extends Component {
  @tracked working = false;

  @action
  async retry() {
    if (this.working) {
      return;
    }
    this.working = true;
    await this.args.onRetry();
    this.working = false;
  }

  <template>
    {{#if @failed}}
      <div class="npn-drafts-failed">
        <p role="alert">{{i18n "npn_submissions.form.drafts.failed"}}</p>
        <NpnWorkingButton
          @label="npn_submissions.form.try_again"
          @action={{this.retry}}
          @working={{this.working}}
          class="btn-default"
        />
      </div>
    {{/if}}
  </template>
}
