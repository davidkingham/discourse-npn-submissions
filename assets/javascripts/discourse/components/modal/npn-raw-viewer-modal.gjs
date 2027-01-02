import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { trustHTML } from "@ember/template";
import { modifier } from "ember-modifier";
import { eq } from "discourse/truth-helpers";
import DModal from "discourse/ui-kit/d-modal";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import {
  aspectRatio,
  COMPARE_MODES,
  compareMode,
} from "../../lib/npn-raw-file";

const KEY_STEP = 5;

// The raw file and the finished photograph, large. @model is the topic's
// `npn_raw_file`: { raw, finished, note, compare }.
export default class NpnRawViewerModal extends Component {
  // How much of the raw file shows, in percent from the left.
  @tracked position = 50;
  @tracked mode = compareMode(
    this.args.model.compare,
    this.args.model.raw,
    this.args.model.finished
  );

  // Drags are followed on the whole photograph: a touch on a range input that
  // misses its small handle does nothing in some browsers.
  followPointer = modifier((element) => {
    const start = (event) => {
      if (event.button === 0) {
        element.setPointerCapture(event.pointerId);
        this.moveTo(event.clientX, element);
      }
    };
    const move = (event) => {
      if (element.hasPointerCapture(event.pointerId)) {
        this.moveTo(event.clientX, element);
      }
    };
    element.addEventListener("pointerdown", start);
    element.addEventListener("pointermove", move);
    return () => {
      element.removeEventListener("pointerdown", start);
      element.removeEventListener("pointermove", move);
    };
  });

  get frameStyle() {
    const ratio = aspectRatio(this.args.model.finished) ?? 1.5;
    return trustHTML(
      `--ratio:${Number(ratio)};--position:${Number(this.position)}%;`
    );
  }

  get positionText() {
    return i18n("npn_submissions.raw_file.position", {
      percent: Math.round(this.position),
    });
  }

  @action
  setMode(mode) {
    this.mode = mode;
  }

  moveTo(x, element) {
    const { left, width } = element.getBoundingClientRect();
    const percent = ((x - left) / width) * 100;
    this.position = Math.max(0, Math.min(100, percent));
  }

  @action
  slide(event) {
    this.position = Number(event.target.value);
  }

  <template>
    <DModal
      @title={{i18n "npn_submissions.raw_file.viewer_title"}}
      @closeModal={{@closeModal}}
      class="npn-raw-viewer"
    >
      <:body>
        <div
          class="npn-raw-viewer__modes"
          role="group"
          aria-label={{i18n "npn_submissions.raw_file.compare_label"}}
        >
          {{#each COMPARE_MODES as |mode|}}
            <button
              type="button"
              class="npn-raw-viewer__mode
                {{if (eq mode this.mode) 'is-selected'}}"
              aria-pressed={{if (eq mode this.mode) "true" "false"}}
              {{on "click" (fn this.setMode mode)}}
            >{{i18n
                (if
                  (eq mode "slider")
                  "npn_submissions.raw_file.slider"
                  "npn_submissions.raw_file.side_by_side"
                )
              }}</button>
          {{/each}}
        </div>

        <div class="npn-raw-viewer__layout {{if @model.note '--with-note'}}">
          {{#if (eq this.mode "slider")}}
            <div class="npn-raw-viewer__stage">
              <div
                class="npn-raw-viewer__slider"
                style={{this.frameStyle}}
                {{this.followPointer}}
              >
                <img
                  src={{@model.finished.url}}
                  alt={{i18n "npn_submissions.raw_file.finished"}}
                  draggable="false"
                />
                <img
                  class="npn-raw-viewer__raw"
                  src={{@model.raw.url}}
                  alt={{i18n "npn_submissions.raw_file.raw"}}
                  draggable="false"
                />
                <span class="npn-raw-viewer__tag --raw" aria-hidden="true">
                  {{i18n "npn_submissions.raw_file.raw"}}
                </span>
                <span class="npn-raw-viewer__tag --finished" aria-hidden="true">
                  {{i18n "npn_submissions.raw_file.finished"}}
                </span>
                <input
                  class="npn-raw-viewer__range"
                  type="range"
                  min="0"
                  max="100"
                  step={{KEY_STEP}}
                  value={{this.position}}
                  aria-label={{i18n "npn_submissions.raw_file.slider_label"}}
                  aria-valuetext={{this.positionText}}
                  {{on "input" this.slide}}
                />
                <span class="npn-raw-viewer__handle" aria-hidden="true">
                  {{dIcon "left-right"}}
                </span>
              </div>
            </div>
          {{else}}
            <div class="npn-raw-viewer__pair">
              <figure class="npn-raw-viewer__figure">
                <img
                  src={{@model.raw.url}}
                  alt={{i18n "npn_submissions.raw_file.raw"}}
                />
                <figcaption>{{i18n "npn_submissions.raw_file.raw"}}</figcaption>
              </figure>
              <figure class="npn-raw-viewer__figure">
                <img
                  src={{@model.finished.url}}
                  alt={{i18n "npn_submissions.raw_file.finished"}}
                />
                <figcaption>{{i18n
                    "npn_submissions.raw_file.finished"
                  }}</figcaption>
              </figure>
            </div>
          {{/if}}

          {{#if @model.note}}
            <aside class="npn-raw-viewer__note">
              <h3>{{i18n "npn_submissions.raw_file.note_heading"}}</h3>
              <p>{{@model.note}}</p>
            </aside>
          {{/if}}
        </div>
      </:body>
    </DModal>
  </template>
}
