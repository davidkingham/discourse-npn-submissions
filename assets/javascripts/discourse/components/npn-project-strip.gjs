import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import { numberLabel } from "../lib/npn-sequence";

const COLLAPSED_KEY = "npn_project_strip_collapsed";

// Fired when a thumbnail is clicked. discourse-npn-critique-reply listens
// and shows that image in its composer image panel (the larger view above
// the writing area), opening the panel if it is closed.
const SHOW_COMPOSER_IMAGE_EVENT = "npn-critique-reply:show-composer-image";

// A compact, numbered thumbnail strip of the project's images pinned at the top
// of the reply composer, so critics can refer to "Image 4" without scrolling
// back up the topic. Also the most visible entry point to the
// Suggest-a-Sequence builder. Collapsible; the choice is remembered per
// browser.
//
// Where the critique-reply plugin's composer image panel is available, each
// thumbnail is a button that opens that image in it. Without the panel the
// thumbnails stay plain images, so nothing looks clickable that isn't.
export default class NpnProjectStrip extends Component {
  @service keyValueStore;
  @service npnSequenceBuilder;
  @service appEvents;
  @service site;
  @service siteSettings;

  @tracked collapsed = this.keyValueStore.get(COLLAPSED_KEY) === "true";

  get images() {
    if (this.args.model?.action !== "reply") {
      return null;
    }
    return this.npnSequenceBuilder.imagesFor(this.args.model?.topic);
  }

  get tiles() {
    const images = this.images;
    if (!images) {
      return [];
    }
    return [...images.originals, ...(images.alternates ?? [])].map((image) => ({
      image,
      src: image.sheet_url || image.url,
      label: numberLabel(image.number),
      title: image.caption
        ? `${numberLabel(image.number)}: ${image.caption}`
        : numberLabel(image.number),
      isAlternate: image.number.startsWith("A"),
    }));
  }

  // The other plugin's panel: on, and not on phones (it isn't shown there).
  get opensImage() {
    return (
      !!this.siteSettings.npn_critique_reply_enabled &&
      !!this.siteSettings.npn_critique_reply_composer_image_panel &&
      !this.site.mobileView
    );
  }

  @action
  showImage(tile) {
    this.appEvents.trigger(SHOW_COMPOSER_IMAGE_EVENT, {
      topicId: this.args.model?.topic?.id,
      number: tile.image.number,
    });
  }

  @action
  toggle() {
    this.collapsed = !this.collapsed;
    this.keyValueStore.set({
      key: COLLAPSED_KEY,
      value: String(this.collapsed),
    });
  }

  get suggestLabel() {
    return this.npnSequenceBuilder.buttonLabelFor(this.images);
  }

  @action
  openBuilder() {
    this.npnSequenceBuilder.open({
      images: this.images,
      onInsert: (markup, label) =>
        this.npnSequenceBuilder.insertIntoComposer(markup, label),
    });
  }

  <template>
    {{#if this.images}}
      <div class="npn-project-strip {{if this.collapsed 'is-collapsed'}}">
        <div class="npn-project-strip__head">
          <span class="npn-project-strip__title">
            {{i18n "npn_submissions.sequence.strip_title"}}
          </span>
          <DButton
            @action={{this.openBuilder}}
            @icon="film"
            @label={{this.suggestLabel}}
            class="btn-default btn-small npn-project-strip__suggest"
          />
          <DButton
            @action={{this.toggle}}
            @label={{if
              this.collapsed
              "npn_submissions.sequence.strip_show"
              "npn_submissions.sequence.strip_hide"
            }}
            class="btn-flat btn-small npn-project-strip__toggle"
          />
        </div>
        {{#unless this.collapsed}}
          <div class="npn-project-strip__tiles">
            {{#each this.tiles as |tile|}}
              <figure
                class="npn-project-strip__tile
                  {{if tile.isAlternate 'is-alternate'}}"
                title={{tile.title}}
              >
                {{#if this.opensImage}}
                  <button
                    type="button"
                    class="npn-project-strip__open"
                    aria-label={{i18n
                      "npn_submissions.sequence.strip_open_image"
                      label=tile.label
                    }}
                    {{on "click" (fn this.showImage tile)}}
                  >
                    <img src={{tile.src}} alt="" loading="lazy" />
                  </button>
                {{else}}
                  <img src={{tile.src}} alt={{tile.label}} loading="lazy" />
                {{/if}}
                <figcaption>{{tile.label}}</figcaption>
              </figure>
            {{/each}}
          </div>
        {{/unless}}
      </div>
    {{/if}}
  </template>
}
