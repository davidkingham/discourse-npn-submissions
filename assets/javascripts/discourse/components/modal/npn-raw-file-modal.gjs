import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import DModalCancel from "discourse/ui-kit/d-modal-cancel";
import { i18n } from "discourse-i18n";
import { refuseUnsupportedColourProfile } from "../../lib/npn-colour-profile";
import { refuseUnshownKind } from "../../lib/npn-photo-kind";
import { sendFile } from "../../lib/npn-send-file";
import {
  popupUploadError,
  refuseOversizedUpload,
} from "../../lib/npn-upload-size";
import NpnRawFileField from "../npn-raw-file-field";
import NpnWorkingButton from "../npn-working-button";

// Adds a raw file to a post that is already there, or changes or removes it.
// @model: { editor (the topic's `npn_raw_file_editor`), rawFile (its
// `npn_raw_file`, or null), onChange(rawFile) }.
export default class NpnRawFileModal extends Component {
  @service dialog;
  @service siteSettings;

  @tracked upload = this.args.model.rawFile?.raw ?? null;
  @tracked note = this.args.model.rawFile?.note ?? "";
  @tracked compare = this.args.model.rawFile?.compare ?? null;
  @tracked uploading = false;
  @tracked saving = false;

  get url() {
    const { submission_id } = this.args.model.editor;
    return `/npn-submissions/submissions/${submission_id}/raw-file`;
  }

  get title() {
    return this.args.model.rawFile
      ? i18n("npn_submissions.raw_file.change")
      : i18n("npn_submissions.raw_file.add");
  }

  get cantSave() {
    return (
      !this.upload ||
      this.uploading ||
      this.upload.id === this.args.model.editor.finished.id
    );
  }

  @action
  async addFile([file]) {
    if (!file || this.uploading) {
      return;
    }
    const { dialog, siteSettings } = this;
    const services = { dialog, siteSettings };
    this.uploading = true;
    try {
      if (
        (await refuseUnshownKind(file, services)) ||
        refuseOversizedUpload(file, services) ||
        (await refuseUnsupportedColourProfile(file, services))
      ) {
        return;
      }
      const upload = await sendFile(file);
      if (upload) {
        this.upload = upload;
      }
    } catch (e) {
      popupUploadError(e, file, services);
    } finally {
      this.uploading = false;
    }
  }

  @action
  clearFile() {
    this.upload = null;
  }

  @action
  setNote(note) {
    this.note = note;
  }

  @action
  setCompare(mode) {
    this.compare = mode;
  }

  @action
  async save() {
    this.saving = true;
    try {
      const { raw_file } = await ajax(this.url, {
        type: "PUT",
        contentType: "application/json",
        data: JSON.stringify({
          upload_id: this.upload.id,
          note: this.note,
          compare: this.compare,
        }),
        ignoreUnsent: false,
      });
      this.args.model.onChange(raw_file);
      this.args.closeModal();
    } catch (e) {
      popupAjaxError(e);
    } finally {
      this.saving = false;
    }
  }

  @action
  async remove() {
    this.saving = true;
    try {
      await ajax(this.url, { type: "DELETE", ignoreUnsent: false });
      this.args.model.onChange(null);
      this.args.closeModal();
    } catch (e) {
      popupAjaxError(e);
    } finally {
      this.saving = false;
    }
  }

  <template>
    <DModal
      @title={{this.title}}
      @closeModal={{@closeModal}}
      @dismissable={{not this.saving}}
      class="npn-raw-file-modal"
    >
      <:body>
        <NpnRawFileField
          @upload={{this.upload}}
          @finished={{@model.editor.finished}}
          @note={{this.note}}
          @compare={{this.compare}}
          @busy={{this.uploading}}
          @hidden={{@model.editor.first_impressions}}
          @onFiles={{this.addFile}}
          @onRemove={{this.clearFile}}
          @onNote={{this.setNote}}
          @onCompare={{this.setCompare}}
        />
      </:body>
      <:footer>
        <NpnWorkingButton
          @label="npn_submissions.raw_file.save"
          @action={{this.save}}
          @working={{this.saving}}
          @disabled={{this.cantSave}}
          class="btn-primary"
        />
        {{#if @model.rawFile}}
          <DButton
            @label="npn_submissions.raw_file.remove"
            @action={{this.remove}}
            @disabled={{this.saving}}
            class="btn-danger npn-raw-file-modal__remove"
          />
        {{/if}}
        <DModalCancel @close={{@closeModal}} />
      </:footer>
    </DModal>
  </template>
}
