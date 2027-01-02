import { eq } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";

// What becomes of a photograph on its way from Lightroom.
//
// Args: @state ("waiting", "failed", or nothing).
export default <template>
  {{#if (eq @state "waiting")}}
    <div
      class="npn-image-form__notice npn-image-form__notice--info"
      role="status"
    >
      {{i18n "npn_submissions.form.lightroom.waiting"}}
    </div>
  {{else if (eq @state "failed")}}
    <div class="npn-image-form__notice" role="alert">
      {{i18n "npn_submissions.form.lightroom.failed"}}
    </div>
  {{/if}}
</template>
