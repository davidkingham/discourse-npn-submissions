import Component from "@glimmer/component";
import { service } from "@ember/service";
import routeAction from "discourse/helpers/route-action";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

const HOUR = 3600;
const LONGEST_WAIT_WORTH_SAYING = 48 * HOUR;

// Under the first post of a topic that a reader without a membership gets as
// a preview: how many critiques there are, and the ways in. The critiques
// themselves never reach this reader, so there is nothing here to uncover.
export default class NpnPreviewPanel extends Component {
  static shouldRender({ post }) {
    return post?.post_number === 1 && !!post.topic?.npn_preview;
  }

  @service currentUser;
  @service siteSettings;

  get preview() {
    return this.args.post.topic.npn_preview;
  }

  get heading() {
    const count = this.preview.reply_count;
    return count > 0
      ? i18n("npn_submissions.topic_preview.heading", { count })
      : i18n("npn_submissions.topic_preview.heading_none");
  }

  get firstReply() {
    const seconds = this.preview.first_reply_after;
    if (typeof seconds !== "number" || seconds > LONGEST_WAIT_WORTH_SAYING) {
      return null;
    }
    if (seconds < HOUR) {
      return i18n("npn_submissions.topic_preview.first_reply_within_hour");
    }
    return i18n("npn_submissions.topic_preview.first_reply_hours", {
      count: Math.round(seconds / HOUR),
    });
  }

  // The line about the trial is for guests. Someone signed in may have had
  // theirs, and the Member Hub knows what to offer them.
  get body() {
    const line =
      !this.currentUser && this.siteSettings.npn_submissions_guest_line?.trim();
    return this.preview.reply_count > 0
      ? [i18n("npn_submissions.topic_preview.body"), line]
          .filter(Boolean)
          .join(" ")
      : line;
  }

  get trialUrl() {
    return this.siteSettings.npn_submissions_trial_url;
  }

  get memberHubUrl() {
    return this.siteSettings.npn_submissions_member_hub_url;
  }

  get moreUrl() {
    return this.siteSettings.npn_submissions_topic_preview_more_url;
  }

  <template>
    <section class="npn-preview-panel">
      <h2 class="npn-preview-panel__heading">{{this.heading}}</h2>
      {{#if this.firstReply}}
        <p class="npn-preview-panel__first-reply">{{this.firstReply}}</p>
      {{/if}}
      {{#if this.body}}
        <p class="npn-preview-panel__body">{{this.body}}</p>
      {{/if}}
      <div class="npn-preview-panel__actions">
        {{#if this.currentUser}}
          {{#if this.memberHubUrl}}
            <a
              href={{this.memberHubUrl}}
              class="btn btn-primary npn-preview-panel__member-hub"
            >{{i18n "npn_submissions.topic_preview.member_hub"}}</a>
          {{/if}}
        {{else}}
          {{#if this.trialUrl}}
            <a
              href={{this.trialUrl}}
              class="btn btn-primary npn-preview-panel__trial"
            >{{i18n "npn_submissions.topic_preview.trial"}}</a>
          {{/if}}
          <DButton
            @action={{routeAction "showLogin"}}
            @label="npn_submissions.topic_preview.sign_in"
            class="btn-default npn-preview-panel__sign-in"
          />
        {{/if}}
      </div>
      {{#if this.moreUrl}}
        <a href={{this.moreUrl}} class="npn-preview-panel__more">{{i18n
            "npn_submissions.topic_preview.more"
          }}</a>
      {{/if}}
    </section>
  </template>
}
