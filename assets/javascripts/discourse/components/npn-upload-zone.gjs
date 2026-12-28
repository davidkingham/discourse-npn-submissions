import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { modifier } from "ember-modifier";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { isFileFromOutside } from "../lib/npn-hold-files";
import { isLargePhoto, largePhotoMb } from "../lib/npn-upload-size";
import NpnLargeImageWarning from "./npn-large-image-warning";

// The page gets focus back as the file picker closes, and the "change" event
// can come seconds later (a phone converting an HEIC photo, a file from a cloud
// drive). Waiting this long before calling the picker closed keeps the zone
// answering until the file arrives. "cancel" and "change" end it at once.
const FOCUS_SETTLE_MS = 3000;
// A last resort for a browser that sends neither "cancel" nor focus when the
// picker closes: the "opening your files" line goes after this long.
const CHOOSING_TIMEOUT_MS = 15000;

// Plain timers, not the run loop's: test helpers wait for every run-loop
// timer, so a 15-second one would hold up each click in the tests.

// A modern upload control: click (or keyboard) to browse, or drag files from the
// desktop onto the zone. Emits the chosen files as an array via @onFiles.
//
// The system file picker is outside the page, so a click that opens it changes
// nothing a member (or Clarity) can see. The zone answers every click at once
// ("Opening your files…"), and while the parent uploads what was chosen
// (@busy) it shows the file's name and a thumbnail read from the file itself.
//
// It only reacts to real file drags (dataTransfer contains "Files"), so dragging
// an existing image row to reorder it never activates the zone.
//
// Args: @onFiles (required), @label, @accept, @multiple, @disabled, @busy (the
// parent is uploading what this zone handed it; pass it only for this zone's
// own upload, not a shared flag), @maxFiles (how many files the parent will
// take, for the "Uploading 3 photographs" count), @warnLarge (show the size
// warning as soon as one large photograph is chosen, while it uploads, and
// announce it to screen readers; the parent shows it beside the photograph
// afterwards), @wholeForm (take a file dropped anywhere on the form, for the one
// zone that a member would mean).
export default class NpnUploadZone extends Component {
  @service a11y;
  @service siteSettings;

  @tracked dragging = false;
  // From the click that opens the file picker until it closes.
  @tracked choosing = false;
  // { name, size, count, previewUrl } for what was last chosen or dropped.
  @tracked chosen = null;
  // Another file was held over the zone, or dropped, while it can't take one.
  @tracked tooSoon = false;
  // The browser can't draw this file (HEIC in Chrome, say): name only.
  @tracked previewFailed = false;

  pickerTimer = null;

  // The words go once the zone can take a file again, so that its next wait
  // starts without them.
  forgetTooSoon = modifier((_zone, [disabled]) => {
    return () => {
      if (disabled) {
        this.tooSoon = false;
      }
    };
  });

  // Where a drop counts: on the zone, or with @wholeForm on all of its form.
  takeDrops = modifier((zone, [wholeForm]) => {
    const area = (wholeForm && zone.closest("form")) || zone;
    const handlers = Object.entries({
      dragenter: this.dragOver,
      dragover: this.dragOver,
      dragleave: this.dragLeave,
      drop: this.drop,
    });
    this.zone = zone;
    handlers.forEach((handler) => area.addEventListener(...handler));
    return () =>
      handlers.forEach((handler) => area.removeEventListener(...handler));
  });

  willDestroy() {
    super.willDestroy(...arguments);
    this.stopWatchingPicker();
    this.revokePreview();
  }

  get multiple() {
    return this.args.multiple ?? false;
  }

  get disabled() {
    return !!(this.args.disabled || this.args.busy);
  }

  get busy() {
    return !!this.args.busy;
  }

  get previewUrl() {
    return this.busy && !this.previewFailed ? this.chosen?.previewUrl : null;
  }

  // A batch gets no warning here: "this photograph" would not say which, and
  // each one gets its own as it lands in the list.
  get largeFileSize() {
    return this.args.warnLarge && this.busy && this.chosen?.count === 1
      ? this.chosen.size
      : null;
  }

  get labelText() {
    if (this.disabled && this.tooSoon) {
      return this.busy
        ? `${this.statusText} ${i18n("npn_submissions.upload_zone.too_soon")}`
        : i18n("npn_submissions.upload_zone.too_soon_other");
    }
    return this.statusText;
  }

  get statusText() {
    if (this.busy) {
      const name = this.chosen?.name;
      if (!name) {
        return i18n("npn_submissions.form.uploading");
      }
      return this.chosen.count > 1
        ? i18n("npn_submissions.upload_zone.uploading_several", {
            count: this.chosen.count,
          })
        : i18n("npn_submissions.upload_zone.uploading_one", { name });
    }
    if (this.choosing) {
      return i18n("npn_submissions.upload_zone.opening");
    }
    return this.args.label;
  }

  // A picture dragged out of a web page counts on the zone alone, or moving
  // one of the form's own photographs would add it again.
  hasFiles(event) {
    return this.zone.contains(event.target)
      ? Array.from(event.dataTransfer?.types || []).includes("Files")
      : isFileFromOutside(event);
  }

  // It may be held or dropped far from here, where the words can't be seen.
  show() {
    this.zone.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }

  refuse() {
    if (!this.tooSoon) {
      this.tooSoon = true;
      this.show();
    }
  }

  emit(fileList) {
    const files = Array.from(fileList || []);
    if (files.length) {
      this.remember(files);
      this.announceLarge(files);
      this.args.onFiles?.(files);
    }
  }

  // How many of these files the parent takes: one for a single-file zone, and
  // no more than @maxFiles (the free places in an image list).
  countTaken(files) {
    const limit = this.multiple ? (this.args.maxFiles ?? files.length) : 1;
    return Math.max(1, Math.min(files.length, limit));
  }

  // Keep the file's name and a local thumbnail, so the zone can show what is
  // uploading before the server has it. A batch shows its count instead, since
  // each photograph appears in the list as it finishes.
  remember(files) {
    this.revokePreview();
    const [first] = files;
    const count = this.countTaken(files);
    this.previewFailed = false;
    this.chosen = {
      name: first.name,
      size: first.size,
      count,
      previewUrl:
        count === 1 && first.type?.startsWith("image/")
          ? URL.createObjectURL(first)
          : null,
    };
  }

  // Read the size warning out once, as the files are chosen. Later the photo
  // form moves the cursor to the title, which would cut it off. Each large
  // photograph is named, since a batch can hold several.
  announceLarge(files) {
    if (!this.args.warnLarge) {
      return;
    }
    const large = files
      .slice(0, this.countTaken(files))
      .filter((file) => isLargePhoto(file.size, this.siteSettings));
    if (large.length) {
      const title = i18n("npn_submissions.form.images.large_warning_title", {
        threshold: largePhotoMb(this.siteSettings),
      });
      this.a11y.announce(
        [
          ...large.map((file) => `${file.name}: ${title}`),
          i18n("npn_submissions.form.images.large_warning"),
        ].join(" ")
      );
    }
  }

  revokePreview() {
    if (this.chosen?.previewUrl) {
      URL.revokeObjectURL(this.chosen.previewUrl);
    }
  }

  // Runs for a click anywhere on the zone (the label passes it to the input)
  // and for Enter or Space on the focused input. A disabled input gets no
  // click, so an upload in progress can't open a second picker.
  @action
  pickerOpening() {
    this.stopWatchingPicker();
    this.choosing = true;
    window.addEventListener("focus", this.pageFocused);
    this.pickerTimer = setTimeout(this.pickerClosed, CHOOSING_TIMEOUT_MS);
  }

  @action
  pageFocused() {
    window.removeEventListener("focus", this.pageFocused);
    clearTimeout(this.pickerTimer);
    this.pickerTimer = setTimeout(this.pickerClosed, FOCUS_SETTLE_MS);
  }

  @action
  pickerClosed() {
    this.stopWatchingPicker();
    this.choosing = false;
  }

  stopWatchingPicker() {
    window.removeEventListener("focus", this.pageFocused);
    clearTimeout(this.pickerTimer);
    this.pickerTimer = null;
  }

  @action
  filesChosen(event) {
    // Copy to a real array BEFORE clearing the input: event.target.files is a
    // live FileList, so resetting value (to allow re-picking the same file)
    // would empty it before emit reads it.
    const files = Array.from(event.target.files || []);
    event.target.value = null;
    this.pickerClosed();
    this.emit(files);
  }

  @action
  previewBroken() {
    this.previewFailed = true;
  }

  // A file dragged over a zone that can't take it (mid-upload, say) is still
  // held here, refused, so the browser doesn't open it in place of the form.
  // A refused file never gets to drop(), so the zone says why right away.
  @action
  dragOver(event) {
    if (!this.hasFiles(event)) {
      return;
    }
    if (event.defaultPrevented) {
      // Over a text box or another zone of the form.
      this.dragging = false;
      return;
    }
    event.preventDefault();
    if (this.disabled) {
      event.dataTransfer.dropEffect = "none";
      this.refuse();
      return;
    }
    event.dataTransfer.dropEffect = "copy";
    this.dragging = true;
  }

  @action
  dragLeave(event) {
    // Ignore dragleave bubbling up from child elements; only clear when the
    // pointer actually leaves the zone, or the form with @wholeForm.
    if (!event.currentTarget.contains(event.relatedTarget)) {
      this.dragging = false;
    }
  }

  @action
  drop(event) {
    if (!this.hasFiles(event) || event.defaultPrevented) {
      return;
    }
    event.preventDefault();
    if (this.disabled) {
      this.refuse();
      return;
    }
    this.show();
    this.dragging = false;
    this.emit(event.dataTransfer.files);
  }

  <template>
    <label
      class="npn-upload-zone
        {{if this.dragging 'is-dragging'}}
        {{if this.choosing 'is-choosing'}}
        {{if this.busy 'is-busy'}}
        {{if this.disabled 'is-disabled'}}"
      ...attributes
      {{this.forgetTooSoon this.disabled}}
      {{this.takeDrops @wholeForm}}
    >
      {{#if this.previewUrl}}
        <img
          class="npn-upload-zone__preview"
          src={{this.previewUrl}}
          alt=""
          {{on "error" this.previewBroken}}
        />
      {{/if}}
      {{#if this.busy}}
        <span class="spinner small npn-upload-zone__spinner"></span>
      {{else}}
        {{dIcon "cloud-arrow-up"}}
      {{/if}}
      <span
        class="npn-upload-zone__label"
        aria-live="polite"
      >{{this.labelText}}</span>
      <input
        type="file"
        accept={{@accept}}
        multiple={{this.multiple}}
        disabled={{this.disabled}}
        {{on "click" this.pickerOpening}}
        {{on "cancel" this.pickerClosed}}
        {{on "change" this.filesChosen}}
      />
    </label>
    <NpnLargeImageWarning @filesize={{this.largeFileSize}} />
  </template>
}
