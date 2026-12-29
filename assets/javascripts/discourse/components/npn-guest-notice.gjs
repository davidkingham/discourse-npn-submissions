import Component from "@glimmer/component";
import { service } from "@ember/service";
import routeAction from "discourse/helpers/route-action";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

// What a visitor who isn't signed in sees at /submit. It used to be one grey
// line with nothing to press. Now it offers the two ways forward, as the
// forum's own "this page is for members" page does: sign in, or start the
// 14-day trial. Sign in is the same action as the header's Sign In button.
//
// On the Ask for Help page (@help) the second way is the main site's contact
// form, for someone who can't sign in or has a question before joining.
export default class NpnGuestNotice extends Component {
  @service siteSettings;

  get contactUrl() {
    return this.args.help && this.siteSettings.npn_submissions_contact_url;
  }

  get trialUrl() {
    return !this.contactUrl && this.siteSettings.npn_submissions_trial_url;
  }

  <template>
    <div class="npn-guest-notice">
      <h2 class="npn-guest-notice__title">
        {{#if this.contactUrl}}
          {{i18n "npn_submissions.guest.help_title"}}
        {{else}}
          {{i18n "npn_submissions.guest.title"}}
        {{/if}}
      </h2>
      <p class="npn-guest-notice__body">
        {{#if this.contactUrl}}
          {{i18n "npn_submissions.guest.help_body"}}
        {{else if this.trialUrl}}
          {{i18n "npn_submissions.guest.body"}}
        {{else}}
          {{i18n "npn_submissions.guest.body_no_trial"}}
        {{/if}}
      </p>
      <div class="npn-guest-notice__actions">
        <DButton
          @action={{routeAction "showLogin"}}
          @icon="user"
          @label="npn_submissions.guest.sign_in"
          class="btn-primary npn-guest-notice__sign-in"
        />
        {{#if this.contactUrl}}
          <a
            href={{this.contactUrl}}
            class="btn btn-default npn-guest-notice__contact"
          >
            {{i18n "npn_submissions.contact"}}
          </a>
        {{/if}}
        {{#if this.trialUrl}}
          <a
            href={{this.trialUrl}}
            class="btn btn-default npn-guest-notice__trial"
          >
            {{i18n "npn_submissions.guest.trial"}}
          </a>
        {{/if}}
      </div>
      {{#if this.trialUrl}}
        <p class="npn-guest-notice__note">
          {{i18n "npn_submissions.guest.trial_note"}}
        </p>
      {{/if}}
    </div>
  </template>
}
