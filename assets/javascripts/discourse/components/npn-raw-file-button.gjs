import Component from "@glimmer/component";
import { action, get } from "@ember/object";
import { service } from "@ember/service";
import { REVEAL_EVENT } from "discourse/lib/highlight-html";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import NpnRawFileModal from "./modal/npn-raw-file-modal";
import NpnRawViewerModal from "./modal/npn-raw-viewer-modal";

// Under the finished photograph: "See the raw file" for members, and for the
// photographer a quiet way to add one or change it. @data: { topic, exposed (a
// first-impressions post that has nowhere to hide the button) }.
export default class NpnRawFileButton extends Component {
  @service modal;

  // Through get(), because the topic is a classic model and set() is how the
  // window below says that they changed.
  get rawFile() {
    return get(this.args.data.topic, "npn_raw_file");
  }

  get editor() {
    return get(this.args.data.topic, "npn_raw_file_editor");
  }

  get editLabel() {
    return this.rawFile
      ? "npn_submissions.raw_file.change"
      : "npn_submissions.raw_file.add";
  }

  // The keyboard reaches a button inside blurred notes. The press then only
  // shows the notes, as it does everywhere else in them.
  revealFirst(event) {
    const notes = event.target.closest(".spoiler-blurred");
    notes?.dispatchEvent(new CustomEvent(REVEAL_EVENT));
    return !!notes;
  }

  @action
  view(_, event) {
    if (!this.revealFirst(event)) {
      this.modal.show(NpnRawViewerModal, { model: this.rawFile });
    }
  }

  @action
  edit(_, event) {
    if (!this.revealFirst(event)) {
      this.modal.show(NpnRawFileModal, {
        model: {
          editor: this.editor,
          rawFile: this.rawFile,
          onChange: (rawFile) =>
            this.args.data.topic.set("npn_raw_file", rawFile),
        },
      });
    }
  }

  <template>
    {{#if this.rawFile}}
      <DButton
        @icon="left-right"
        @label="npn_submissions.raw_file.see"
        @action={{this.view}}
        @forwardEvent={{true}}
        class="btn-default btn-small npn-raw-file__see"
      />
      {{#if @data.exposed}}
        <span class="npn-raw-file__first">
          {{i18n "npn_submissions.raw_file.first_impressions"}}
        </span>
      {{/if}}
    {{/if}}
    {{#if this.editor}}
      <DButton
        @label={{this.editLabel}}
        @action={{this.edit}}
        @forwardEvent={{true}}
        class="btn-transparent btn-small npn-raw-file__edit"
      />
    {{/if}}
  </template>
}
