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
export default class NpnMemberNotice extends Component {
  @service siteSettings;

  get hubUrl() {
    return this.siteSettings.npn_submissions_member_hub_url;
  }

  <template>
    <div class="npn-guest-notice npn-member-notice">
      <h2 class="npn-guest-notice__title">
        {{i18n "npn_submissions.member.title"}}
      </h2>
      <p class="npn-guest-notice__body npn-member-notice__body">
        {{i18n "npn_submissions.member.body"}}
        {{i18n "npn_submissions.member.hub"}}
      </p>
      <div class="npn-guest-notice__actions">
        <a href={{this.hubUrl}} class="btn btn-primary npn-member-notice__hub">
          {{i18n "npn_submissions.member.button"}}
        </a>
      </div>
      <p class="npn-guest-notice__note">
        {{i18n "npn_submissions.member.note"}}
      </p>
    </div>
  </template>
}
