import Component from "@glimmer/component";
import { service } from "@ember/service";
import { i18n } from "discourse-i18n";

// What a signed-in account without posting rights sees at /submit: a free
// account, a lapsed member, or a Nature Vision-only subscriber. It used to be
// one red line, "You don't have permission to submit critiques.", with nothing
// to press. Each of those accounts has a different next step (the trial, a
// renewal, adding NPN), and only Memberful knows which one applies, so the
// button goes to the main site's Member Hub, which shows each account its own.
// Laid out like the signed-out notice (npn-guest-notice.gjs), so it shares
// that component's styles.
//
// On the Ask for Help page (@help) the first button is the main site's contact
// form. Someone who can't get back in, or has a question about a payment, needs
// an answer and not a membership.
export default class NpnMemberNotice extends Component {
  @service siteSettings;

  get hubUrl() {
    return this.siteSettings.npn_submissions_member_hub_url;
  }

  get contactUrl() {
    return this.args.help && this.siteSettings.npn_submissions_contact_url;
  }

  <template>
    <div class="npn-guest-notice npn-member-notice">
      {{#if this.contactUrl}}
        <h2 class="npn-guest-notice__title">
          {{i18n "npn_submissions.member.help_title"}}
        </h2>
        <p class="npn-guest-notice__body npn-member-notice__body">
          {{i18n "npn_submissions.member.help_body"}}
        </p>
        <div class="npn-guest-notice__actions">
          <a
            href={{this.contactUrl}}
            class="btn btn-primary npn-guest-notice__contact"
          >
            {{i18n "npn_submissions.contact"}}
          </a>
          <a
            href={{this.hubUrl}}
            class="btn btn-default npn-member-notice__hub"
          >
            {{i18n "npn_submissions.member.button"}}
          </a>
        </div>
        <p class="npn-guest-notice__note">
          {{i18n "npn_submissions.member.help_note"}}
        </p>
      {{else}}
        <h2 class="npn-guest-notice__title">
          {{i18n "npn_submissions.member.title"}}
        </h2>
        <p class="npn-guest-notice__body npn-member-notice__body">
          {{i18n "npn_submissions.member.body"}}
          {{i18n "npn_submissions.member.hub"}}
        </p>
        <div class="npn-guest-notice__actions">
          <a
            href={{this.hubUrl}}
            class="btn btn-primary npn-member-notice__hub"
          >
            {{i18n "npn_submissions.member.button"}}
          </a>
        </div>
        <p class="npn-guest-notice__note">
          {{i18n "npn_submissions.member.note"}}
        </p>
      {{/if}}
    </div>
  </template>
}
