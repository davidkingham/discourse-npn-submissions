import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { Input } from "@ember/component";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { userPath } from "discourse/lib/url";
import { i18n } from "discourse-i18n";

// A member's choice to keep their topics away from readers without a
// membership. It saves as soon as it changes, so it doesn't depend on the
// page's own Save button. It's offered before previews are turned on, so
// that members can choose first.
export default class NpnHideFromVisitors extends Component {
  static shouldRender(args, { siteSettings }) {
    return siteSettings.npn_submissions_enabled;
  }

  @tracked hidden = !!this.args.outletArgs.model.npn_hide_from_visitors;
  @tracked saved = false;

  @action
  async change(event) {
    const hidden = event.target.checked;
    const model = this.args.outletArgs.model;
    this.saved = false;

    try {
      await ajax(userPath(`${model.username_lower}.json`), {
        type: "PUT",
        data: { custom_fields: { npn_hide_from_visitors: hidden } },
      });
      this.hidden = hidden;
      model.set("npn_hide_from_visitors", hidden);
      this.saved = true;
    } catch (error) {
      event.target.checked = this.hidden;
      popupAjaxError(error);
    }
  }

  <template>
    <div class="control-group npn-hide-from-visitors">
      <label class="control-label">{{i18n
          "npn_submissions.hide_from_visitors.title"
        }}</label>
      <div class="controls">
        <label class="checkbox-label">
          <Input
            @type="checkbox"
            @checked={{this.hidden}}
            class="npn-hide-from-visitors__box"
            {{on "change" this.change}}
          />
          {{i18n "npn_submissions.hide_from_visitors.label"}}
        </label>
        <div class="instructions">
          {{i18n "npn_submissions.hide_from_visitors.instructions"}}
        </div>
        {{#if this.saved}}
          <div class="npn-hide-from-visitors__saved" role="status">
            {{i18n "saved"}}
          </div>
        {{/if}}
      </div>
    </div>
  </template>
}
