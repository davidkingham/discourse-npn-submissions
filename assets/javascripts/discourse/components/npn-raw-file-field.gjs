import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { photoAccept } from "../lib/npn-photo-kind";
import {
  COMPARE_MODES,
  compareMode,
  RAW_NOTE_MAX,
  sameShape,
} from "../lib/npn-raw-file";
import NpnUploadZone from "./npn-upload-zone";

// The unedited raw file behind a finished photograph: the file, how the two are
// compared, and what the photographer changed. Used in both image forms and in
// the window that adds one to a post. It keeps nothing itself.
//
// Args: @upload, @finished (the finished photograph's upload), @note, @compare
// (null until the photographer chooses), @busy, @onFiles, @onRemove, @onNote,
// @onCompare, @folded (start as a one-line row), @hidden (the notes of this post
// stay hidden until people have given their first impressions).
export default class NpnRawFileField extends Component {
  @tracked unfolded = false;

  get open() {
    return (
      !this.args.folded ||
      this.unfolded ||
      this.args.busy ||
      !!this.args.upload ||
      !!this.args.note?.trim()
    );
  }

  get isSameFile() {
    return !!this.args.upload && this.args.upload.id === this.args.finished?.id;
  }

  get mode() {
    return compareMode(this.args.compare, this.args.upload, this.args.finished);
  }

  get shapeText() {
    return sameShape(this.args.upload, this.args.finished)
      ? i18n("npn_submissions.raw_file.same_shape")
      : i18n("npn_submissions.raw_file.other_shape");
  }

  @action
  unfold() {
    this.unfolded = true;
  }

  @action
  updateNote(event) {
    this.args.onNote(event.target.value);
  }

  <template>
    {{#if this.open}}
      <div id="npn-raw-file-field" class="npn-raw-field" ...attributes>
        <span class="npn-raw-field__label">
          {{i18n "npn_submissions.raw_file.label"}}
          <span class="npn-optional">{{i18n
              "npn_submissions.form.optional"
            }}</span>
        </span>
        <p class="npn-help">
          {{i18n "npn_submissions.raw_file.help"}}
          {{#if @hidden}}
            {{i18n "npn_submissions.raw_file.help_hidden"}}
          {{/if}}
        </p>

        {{#if @upload}}
          <div class="npn-raw-field__file">
            <img
              class="npn-raw-field__thumb"
              src={{@upload.url}}
              alt={{i18n "npn_submissions.raw_file.raw"}}
            />
            <div class="npn-raw-field__about">
              {{#if this.isSameFile}}
                <p class="npn-field__error" role="alert">
                  {{i18n "npn_submissions.raw_file.same_file"}}
                </p>
              {{else if @finished}}
                <p class="npn-help">{{this.shapeText}}</p>
                <div
                  class="npn-raw-field__modes"
                  role="group"
                  aria-label={{i18n "npn_submissions.raw_file.compare_label"}}
                >
                  {{#each COMPARE_MODES as |mode|}}
                    <button
                      type="button"
                      class="npn-raw-field__mode
                        {{if (eq mode this.mode) 'is-selected'}}"
                      aria-pressed={{if (eq mode this.mode) "true" "false"}}
                      {{on "click" (fn @onCompare mode)}}
                    >{{i18n
                        (if
                          (eq mode "slider")
                          "npn_submissions.raw_file.slider"
                          "npn_submissions.raw_file.side_by_side"
                        )
                      }}</button>
                  {{/each}}
                </div>
              {{/if}}
            </div>
            <DButton
              @icon="trash-can"
              @action={{@onRemove}}
              @title="npn_submissions.raw_file.remove"
              class="btn-flat npn-raw-field__remove"
            />
          </div>
        {{else}}
          <NpnUploadZone
            class="npn-raw-field__zone"
            @accept={{(photoAccept)}}
            @busy={{@busy}}
            @warnLarge={{true}}
            @label={{i18n "npn_submissions.raw_file.drop"}}
            @onFiles={{@onFiles}}
          />
        {{/if}}

        <label class="npn-raw-field__note-label" for="npn-raw-file-note">
          {{i18n "npn_submissions.raw_file.note_label"}}
        </label>
        <textarea
          id="npn-raw-file-note"
          class="npn-raw-field__note"
          rows="4"
          maxlength={{RAW_NOTE_MAX}}
          placeholder={{i18n "npn_submissions.raw_file.note_placeholder"}}
          value={{@note}}
          {{on "input" this.updateNote}}
        ></textarea>
      </div>
    {{else}}
      <button
        type="button"
        class="npn-photo-form__add-row npn-raw-field__add"
        {{on "click" this.unfold}}
      >
        {{dIcon "plus"}}
        <span>{{i18n "npn_submissions.raw_file.add"}}</span>
        <span class="npn-photo-form__add-row-note">
          {{i18n "npn_submissions.photo_form.optional"}}
        </span>
      </button>
    {{/if}}
  </template>
}
