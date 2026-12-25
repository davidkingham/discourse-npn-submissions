import Component from "@glimmer/component";
import { service } from "@ember/service";
import { i18n } from "discourse-i18n";

// One quiet line under the first post of a topic, for readers who aren't
// signed in: what NPN is, what it costs, and one link. The words live in the
// npn_submissions_guest_line setting, so the price and trial can change
// without code. Clearing that setting removes the line.
export default class NpnGuestLine extends Component {
  static shouldRender({ post }, { currentUser, siteSettings }) {
    return (
      !currentUser &&
      post?.post_number === 1 &&
      post.topic?.archetype === "regular" &&
      // The preview panel says the same thing there.
      !post.topic.npn_preview &&
      !!siteSettings.npn_submissions_guest_line?.trim()
    );
  }

  @service siteSettings;

  <template>
    <p class="npn-guest-line">
      {{this.siteSettings.npn_submissions_guest_line}}
      {{#if this.siteSettings.npn_submissions_guest_line_url}}
        <a
          href={{this.siteSettings.npn_submissions_guest_line_url}}
          class="npn-guest-line__link"
        >{{i18n "npn_submissions.guest.line_link"}}</a>
      {{/if}}
    </p>
  </template>
}
