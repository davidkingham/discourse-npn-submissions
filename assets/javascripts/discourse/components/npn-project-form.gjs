import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, get, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import I18n, { i18n } from "discourse-i18n";
import { completeLink } from "../lib/npn-complete-link";
import NpnDraftAutosaver from "../lib/npn-draft-autosaver";
import { listDrafts } from "../lib/npn-draft-requests";
import NpnDraftUploads, { placeForOne } from "../lib/npn-draft-uploads";
import {
  DOUBLE_CLICK_MS,
  focusFieldBySelector,
  goToField,
} from "../lib/npn-focus-field";
import { saveEdit, startEditing } from "../lib/npn-form-edit";
import { createHangImage } from "../lib/npn-hang-image";
import { openDraft } from "../lib/npn-open-draft";
import { photoAccept } from "../lib/npn-photo-kind";
import { submitForm } from "../lib/npn-submit";
import {
  presentationMode,
  resolveHang,
  resolveOrders,
} from "../lib/npn-wall-layout";
import NpnAutosaveStatus from "./npn-autosave-status";
import NpnDraftList from "./npn-draft-list";
import NpnDraftsFailed from "./npn-drafts-failed";
import NpnEditIntro from "./npn-edit-intro";
import NpnExpandableExample from "./npn-expandable-example";
import NpnField from "./npn-field";
import NpnHangEditor from "./npn-hang-editor";
import NpnHangWall from "./npn-hang-wall";
import NpnImageList from "./npn-image-list";
import NpnLargeImageWarning from "./npn-large-image-warning";
import NpnLockedImages from "./npn-locked-images";
import NpnPreviewModal from "./npn-preview-modal";
import NpnTagChooser from "./npn-tag-chooser";
import NpnTagMultiSelect from "./npn-tag-multi-select";
import NpnUploadZone from "./npn-upload-zone";
import NpnWorkingButton from "./npn-working-button";

const METHODS = ["images", "pdf", "url"];
// What feedback the photographer wants (pick at least one). Mirrors
// Submission::PROJECT_FEEDBACK_TYPES; the critique workspace puts the matching
// tools first. These replaced the old artistic / technical / both focus
// question, which the server now derives from them.
const FEEDBACK_TYPES = [
  "cohesion",
  "sequence",
  "edit",
  "individual",
  "presentation",
  "technical",
];

// The focus the old form asked for, derived from the chosen types (used for
// the Questions-for-critics examples; the server derives the same).
function focusFor(types) {
  if (!types.includes("technical")) {
    return "artistic";
  }
  return types.length > 1 ? "both" : "technical";
}
const INTENTS = [
  "gallery",
  "lwfull",
  "lwis",
  "on",
  "magazine",
  "web",
  "book",
  "fun",
  "other",
];

// Project-specific Feedback Requested examples, keyed by feedback focus. Keys map
// to i18n entries under form.project.examples.feedback.<focus>.items.*
const FOCUS_EXAMPLE_KEYS = {
  artistic: [
    "cohesive",
    "belong",
    "communicate",
    "weaker",
    "rhythm",
    "consistent",
  ],
  technical: [
    "processing",
    "weaker_tech",
    "exposure",
    "presentation",
    "format",
    "layout",
  ],
  both: [
    "cohesive",
    "weaker",
    "communicate",
    "processing",
    "weaker_tech",
    "presentation",
  ],
};

// Project Critique: a body of work (uploaded images, a PDF, or a link) with a
// fixed set of reflective questions. Reuses the shared upload/list, field,
// preview-modal, draft, daily-limit and tag-constraint patterns; the project
// post markdown is built server-side by ProjectPostBuilder.
export default class NpnProjectForm extends Component {
  @service router;
  @service siteSettings;
  @service modal;
  @service dialog;

  @tracked title = "";
  @tracked method = null;
  @tracked feedbackTypes = [];
  @tracked images = [];
  @tracked alternates = [];
  // The photographer's hang ("Hang your show"), in the saved shape (see
  // lib/npn-wall-layout serializeHang); null = the goal's defaults.
  @tracked hang = null;
  // The wall image for the post couldn't be drawn (the post falls back to
  // the plain overview); shown so it isn't a silent difference.
  @tracked hangImageFailed = false;
  @tracked hangImageFailure = null;
  @tracked pdfUpload = null;
  // Required for PDF / URL projects so the topic has a thumbnail in topic lists.
  @tracked representativeImage = null;
  @tracked linkUrl = "";
  @tracked linkDescription = "";
  @tracked tags = [];
  @tracked tagsConstrained = false;
  @tracked allowedTags = [];
  @tracked fields = {};
  @tracked draftId = null;
  @tracked drafts = [];
  // The list couldn't be loaded, so it says nothing about what is saved.
  @tracked draftsFailed = false;
  @tracked submitting = false;
  @tracked previewing = false;
  @tracked limitReached = false;
  @tracked attemptedSubmit = false;
  // When a press on Submit or Preview last brought up the list of what is missing.
  listedAt = 0;
  // Edit-with-form mode (/submit?edit=<id>): saves back over the published
  // post. See ../lib/npn-form-edit.js. Once others have replied the project
  // media (method, images, alternates, PDF, link, representative image) is
  // read-only.
  editing = false;
  imagesLocked = false;
  // The drawn wall image for the post, and what it was drawn from, so an
  // unchanged hang isn't redrawn and re-uploaded on every preview/submit.
  hangImageUploadId = null;
  hangOrderImageUploadIds = [];
  hangImageKey = null;
  editedOutsideForm = false;
  editSubmissionId = null;
  editTopicUrl = null;

  // The files on their way to this form's draft. See npn-draft-uploads.js.
  // An alternate can't repeat a project image.
  uploads = new NpnDraftUploads(this, {
    images: {
      draftKey: "images",
      entries: () => this.images,
      change: (next) => this.setImages(next),
      max: () => this.maxImages,
      takenIds: () => this.alternateUploadIds,
    },
    alternates: {
      draftKey: "alternates",
      entries: () => this.alternates,
      change: (next) => this.setAlternates(next),
      max: () => this.maxAlternates,
      takenIds: () => this.imageUploadIds,
    },
    pdfUpload: {
      ...placeForOne(this, "pdfUpload", "pdf_upload_id"),
      anyKind: true,
    },
    representativeImage: placeForOne(
      this,
      "representativeImage",
      "representative_image_upload_id"
    ),
  });

  constructor() {
    super(...arguments);
    this.autosaver = new NpnDraftAutosaver({
      buildPayload: () => this.buildPayload(),
      hasContent: () => this.hasMeaningfulContent || this.uploads.any,
      getDraftId: () => this.draftId,
      // No loadDrafts here: the new draft is the active one and is excluded from
      // the resume list, so refreshing would only risk a layout jump.
      setDraftId: (id) => {
        this.draftId = id;
      },
      onKeptBoth: () => this.loadDrafts(),
    });
    if (startEditing(this, this.args.editState)) {
      this.hydrate(this.args.editState.submission);
    } else {
      this.loadDrafts();
      this.loadDailyLimit();
    }
    this.loadDescriptiveTags();
  }

  willDestroy() {
    super.willDestroy(...arguments);
    this.autosaver.teardown();
    this.uploads.teardown();
  }

  // Target category for this submission type — gives DEditor category-scoped
  // @mention/#hashtag autocomplete. Stored as a string setting; null if unset.
  get categoryId() {
    return (
      parseInt(this.siteSettings.npn_submissions_project_category_id, 10) ||
      null
    );
  }

  // Autosave begins only once there's something worth keeping.
  get hasMeaningfulContent() {
    return (
      this.title.trim().length > 0 ||
      !!this.method ||
      this.images.length > 0 ||
      this.alternates.length > 0 ||
      !!this.pdfUpload ||
      !!this.representativeImage ||
      this.linkUrl.trim().length > 0 ||
      this.linkDescription.trim().length > 0 ||
      this.tags.length > 0 ||
      Object.values(this.fields).some((v) => (v || "").trim().length > 0)
    );
  }

  get uploading() {
    return this.uploads.any;
  }

  scheduleAutosave() {
    this.autosaver.schedule();
  }

  // --- Init fetches ----------------------------------------------------------

  @action
  async loadDrafts() {
    this.draftsFailed = !(await listDrafts((drafts) => {
      this.drafts = drafts
        .filter((draft) => draft.submission_type === "project")
        .map((draft) => ({ ...draft, label: this.draftLabel(draft) }));
    }));
  }

  async loadDailyLimit() {
    try {
      const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
      const result = await ajax("/npn-submissions/daily-limit", {
        data: { tz },
      });
      this.limitReached = !!result.limit_reached;
    } catch {
      this.limitReached = false;
    }
  }

  async loadDescriptiveTags() {
    try {
      const result = await ajax("/npn-submissions/descriptive-tags");
      this.tagsConstrained = !!result.constrained;
      this.allowedTags = result.tags || [];
    } catch {
      this.tagsConstrained = false;
      this.allowedTags = [];
    }
  }

  draftLabel(draft) {
    const title = (draft.title || "").trim();
    if (title) {
      return title;
    }
    const date = draft.updated_at
      ? new Date(draft.updated_at).toLocaleDateString(undefined, {
          month: "short",
          day: "numeric",
        })
      : null;
    const untitled = i18n("npn_submissions.form.drafts.untitled");
    return date ? `${untitled} — ${date}` : untitled;
  }

  // Drafts the user could resume — excludes the one they're actively editing, so
  // the panel doesn't pop in (and jump the layout) when autosave creates it.
  get resumableDrafts() {
    return this.drafts.filter((draft) => draft.id !== this.draftId);
  }

  get hasDrafts() {
    return this.resumableDrafts.length > 0;
  }

  get guidelinesUrl() {
    return this.siteSettings.npn_submissions_project_guidelines_url;
  }

  // --- Cards / options -------------------------------------------------------

  get methodCards() {
    return METHODS.map((id) => ({
      id,
      title: i18n(`npn_submissions.form.project.methods.${id}.title`),
      description: i18n(
        `npn_submissions.form.project.methods.${id}.description`,
        { limit: this.uploadLimit }
      ),
    }));
  }

  // The forum's own limit for one file, worded as its refusals word it.
  get uploadLimit() {
    return I18n.toHumanSize(this.siteSettings.max_attachment_size_kb * 1024);
  }

  get intentCards() {
    return this.intentOptions.map((option) => ({
      id: option.id,
      title: option.name,
      selected: this.intentValue === option.id,
    }));
  }

  // How the project will be presented, from the goal (see
  // lib/npn-wall-layout presentationMode): hang / page / sequence / selection.
  get presentationMode() {
    return presentationMode(this.intentValue);
  }

  // Feedback cards that make sense for this project: no sequence feedback
  // when the publisher sequences it (LensWork, On Landscape), and
  // presentation feedback only when the photographer lays it out (a hang, a
  // web gallery or a book of uploaded images).
  get visibleFeedbackTypes() {
    const mode = this.presentationMode;
    return FEEDBACK_TYPES.filter((id) => {
      if (id === "sequence") {
        return mode !== "selection";
      }
      if (id === "presentation") {
        return this.method === "images" && this.presentationEditable;
      }
      return true;
    });
  }

  get chosenFeedbackTypes() {
    const visible = this.visibleFeedbackTypes;
    return this.feedbackTypes.filter((t) => visible.includes(t));
  }

  get feedbackTypeCards() {
    const mode = this.presentationMode;
    return this.visibleFeedbackTypes.map((id) => ({
      id,
      title: i18n(`npn_submissions.form.project.feedback_types.${id}.title`),
      description: i18n(
        // For a selection, "the edit" is the whole question.
        id === "edit" && mode === "selection"
          ? "npn_submissions.form.project.feedback_types.edit.selection_description"
          : `npn_submissions.form.project.feedback_types.${id}.description`
      ),
      selected: this.feedbackTypes.includes(id),
    }));
  }

  // --- Presentation section (adapts to the goal) ----------------------------

  get showPresentation() {
    return this.method === "images" && this.images.length > 0;
  }

  get presentationHeading() {
    return i18n(`npn_submissions.hang.modes.${this.presentationMode}.heading`);
  }

  get presentationHelp() {
    return i18n(`npn_submissions.hang.modes.${this.presentationMode}.help`);
  }

  // A hang, a web gallery or a book is laid out by the photographer.
  get presentationEditable() {
    const mode = this.presentationMode;
    return mode === "hang" || mode === "page" || mode === "spreads";
  }

  // Alternates as numbered prints ("A1"…): a book's cover may be one.
  get hangAlternates() {
    return this.alternates.map((entry, index) => ({
      number: `A${index + 1}`,
      upload_id: entry.upload.id,
      url: entry.upload.url,
      width: entry.upload.width,
      height: entry.upload.height,
    }));
  }

  get hangPool() {
    return [...this.hangImages, ...this.hangAlternates];
  }

  // A book, magazine or selection shows the plain numbered wall readers
  // will see at the top of the post.
  get presentationPreview() {
    return !this.presentationEditable;
  }

  get previewHang() {
    return resolveHang(
      this.hang,
      this.intentValue,
      this.hangImages,
      this.hangPool
    );
  }

  @action
  noop() {}

  get intentOptions() {
    return INTENTS.map((id) => ({
      id,
      // The stored value "other" is intentionally kept as the option id
      // (don't churn existing drafts/posts), but its i18n key is
      // `other_use` so Discourse core's i18n_lint doesn't mistake the
      // intents dictionary for a pluralization group. See client.en.yml.
      name: i18n(
        `npn_submissions.form.project.intents.${id === "other" ? "other_use" : id}`
      ),
    }));
  }

  get intentValue() {
    return this.fields.project_intent || null;
  }

  // --- Tag chooser -----------------------------------------------------------

  get allowedTagContent() {
    return this.allowedTags.map((name) => ({ id: name, name }));
  }

  // --- Image limits / warnings ----------------------------------------------

  get maxImages() {
    return (
      parseInt(this.siteSettings.npn_submissions_max_project_images, 10) || 12
    );
  }

  get minImages() {
    return (
      parseInt(this.siteSettings.npn_submissions_min_project_images, 10) || 6
    );
  }

  get maxAlternates() {
    return 6;
  }

  // Upload ids in each list, so the two lists can exclude each other's images
  // and the same file can't be both a project image and an alternate.
  get imageUploadIds() {
    return this.images.map((entry) => entry.upload.id);
  }

  get alternateUploadIds() {
    return this.alternates.map((entry) => entry.upload.id);
  }

  // Soft, non-blocking recommendation: warn when the member has added at least
  // one image but fewer than the recommended minimum.
  get belowRecommendedImages() {
    return (
      this.method === "images" &&
      this.images.length > 0 &&
      this.images.length < this.minImages
    );
  }

  // --- Feedback Requested examples (adapt to focus) --------------------------

  get feedbackExampleProps() {
    const focus = this.chosenFeedbackTypes.length
      ? focusFor(this.chosenFeedbackTypes)
      : null;
    if (!focus) {
      return {
        neutral: i18n("npn_submissions.form.project.examples.feedback.neutral"),
      };
    }
    return {
      summary: i18n(
        `npn_submissions.form.project.examples.feedback.${focus}.summary`
      ),
      items: (FOCUS_EXAMPLE_KEYS[focus] || []).map((key) =>
        i18n(
          `npn_submissions.form.project.examples.feedback.${focus}.items.${key}`
        )
      ),
    };
  }

  // --- Field definitions -----------------------------------------------------

  field(key, { labelKey, helpKey = null, required = false, examples = null }) {
    const missing =
      required &&
      this.attemptedSubmit &&
      (this.fields[key] || "").trim().length === 0;
    return {
      key,
      fieldId: `npn-field-${key}`,
      label: i18n(`npn_submissions.form.project.fields.${labelKey}.label`),
      help: helpKey
        ? i18n(`npn_submissions.form.project.fields.${helpKey}.help`)
        : null,
      required,
      examples,
      error: missing ? i18n("npn_submissions.form.field_required") : null,
    };
  }

  // Project Description comes before the feedback focus (per the product flow).
  get descriptionField() {
    return this.field("project_description", {
      labelKey: "project_description",
      helpKey: "project_description",
      required: true,
    });
  }

  // Rendered after the feedback focus, since Feedback Requested adapts to it.
  // Order mirrors the natural narrative: what the project is (Brief Project
  // Description, rendered earlier) → creative direction → self-critique →
  // feedback requested.
  get postFocusFields() {
    return [
      this.field("creative_direction", {
        labelKey: "creative_direction",
        helpKey: "creative_direction",
        required: true,
      }),
      this.field("feedback_requested", {
        labelKey: "feedback_requested",
        helpKey: "feedback_requested",
        required: true,
        examples: this.feedbackExampleProps,
      }),
    ];
  }

  // --- State helpers ---------------------------------------------------------

  // A save on its way isn't among these. The buttons then wait for it, because
  // one that is turned off loses the keyboard's place.
  get busy() {
    return this.uploading || this.submitting || this.previewing;
  }

  get submitDisabled() {
    return this.busy || (!this.editing && this.limitReached);
  }

  get pdfFileLabel() {
    if (!this.pdfUpload) {
      return null;
    }
    const size = this.pdfUpload.human_filesize;
    return size
      ? `${this.pdfUpload.original_filename} (${size})`
      : this.pdfUpload.original_filename;
  }

  get mediaComplete() {
    if (this.method === "images") {
      return this.images.length > 0;
    }
    if (this.method === "pdf") {
      return !!this.pdfUpload && !!this.representativeImage;
    }
    if (this.method === "url") {
      return this.isValidUrl(this.linkUrl) && !!this.representativeImage;
    }
    return false;
  }

  // PDF/URL projects require a representative image; uploaded-image projects do
  // not (the first image represents the topic).
  get needsRepresentativeImage() {
    return this.method === "pdf" || this.method === "url";
  }

  isValidUrl(value) {
    const url = completeLink(value);
    if (!url) {
      return false;
    }
    try {
      const parsed = new URL(url);
      return parsed.protocol === "http:" || parsed.protocol === "https:";
    } catch {
      return false;
    }
  }

  // Per-field "needs attention" flags, true only after a submit attempt. Drive
  // the red highlight on the non-NpnField fields (the NpnFields use @error).
  get titleMissing() {
    return this.attemptedSubmit && this.title.trim().length === 0;
  }

  get methodMissing() {
    return this.attemptedSubmit && !this.method;
  }

  get mediaMissing() {
    return this.attemptedSubmit && !!this.method && !this.mediaComplete;
  }

  // One message beside each thing a PDF or link project still needs.
  get pdfMissing() {
    return this.mediaMissing && !this.pdfUpload;
  }

  get linkError() {
    if (!this.mediaMissing || this.isValidUrl(this.linkUrl)) {
      return null;
    }
    return this.linkUrl.trim()
      ? i18n("npn_submissions.form.project.media.url_invalid")
      : i18n("npn_submissions.form.project.media.url_missing");
  }

  // The topic image is the only file still to come, so a file dropped beside its
  // box is meant for it. Before that, a PDF project has two boxes. While one of
  // them uploads, neither takes a file, and this one says so.
  get oneMediaBox() {
    return this.method === "url" || !!this.pdfUpload || this.uploading;
  }

  get representativeImageMissing() {
    return this.mediaMissing && !this.representativeImage;
  }

  get feedbackTypesMissing() {
    return this.attemptedSubmit && this.chosenFeedbackTypes.length === 0;
  }

  get intentMissing() {
    return (
      this.attemptedSubmit &&
      (this.fields.project_intent || "").trim().length === 0
    );
  }

  get tagsMissing() {
    return this.attemptedSubmit && this.tags.length === 0;
  }

  // Mirrors the backend's required-field rules so we can guide inline.
  get canSubmitClientSide() {
    return (
      this.title.trim().length > 0 &&
      !!this.method &&
      this.mediaComplete &&
      this.chosenFeedbackTypes.length > 0 &&
      this.tags.length > 0 &&
      (this.fields.project_description || "").trim().length > 0 &&
      (this.fields.creative_direction || "").trim().length > 0 &&
      (this.fields.feedback_requested || "").trim().length > 0 &&
      (this.fields.project_intent || "").trim().length > 0
    );
  }

  get missingRequirements() {
    const missing = [];
    const add = (label, selector) => missing.push({ label, selector });

    if (this.title.trim().length === 0) {
      add(
        i18n("npn_submissions.form.project.title_label"),
        "#npn-project-title"
      );
    }
    if (!this.method) {
      add(
        i18n("npn_submissions.form.project.method_label"),
        "#npn-project-method"
      );
    } else if (this.needsRepresentativeImage) {
      if (this.method === "pdf" && !this.pdfUpload) {
        add(
          i18n("npn_submissions.form.project.media.pdf_label"),
          "#npn-project-pdf"
        );
      }
      if (this.method === "url" && !this.isValidUrl(this.linkUrl)) {
        add(
          i18n("npn_submissions.form.project.media.url_label"),
          "#npn-project-url"
        );
      }
      if (!this.representativeImage) {
        add(
          i18n("npn_submissions.form.project.media.rep_label"),
          "#npn-project-representative-image"
        );
      }
    } else if (!this.mediaComplete) {
      add(
        i18n("npn_submissions.form.project.media_label"),
        "#npn-project-media"
      );
    }
    if ((this.fields.project_description || "").trim().length === 0) {
      add(
        i18n("npn_submissions.form.project.fields.project_description.label"),
        "#npn-field-project_description"
      );
    }
    if (this.chosenFeedbackTypes.length === 0) {
      add(
        i18n("npn_submissions.form.project.feedback_types_label"),
        "#npn-project-feedback-types"
      );
    }
    if ((this.fields.creative_direction || "").trim().length === 0) {
      add(
        i18n("npn_submissions.form.project.fields.creative_direction.label"),
        "#npn-field-creative_direction"
      );
    }
    if ((this.fields.feedback_requested || "").trim().length === 0) {
      add(
        i18n("npn_submissions.form.project.fields.feedback_requested.label"),
        "#npn-field-feedback_requested"
      );
    }
    if ((this.fields.project_intent || "").trim().length === 0) {
      add(
        i18n("npn_submissions.form.project.intent_label"),
        "#npn-project-intent"
      );
    }
    if (this.tags.length === 0) {
      add(i18n("npn_submissions.form.tags_label"), "#npn-project-tags");
    }
    return missing;
  }

  get showValidationSummary() {
    return this.attemptedSubmit && this.missingRequirements.length > 0;
  }

  // --- Actions: simple inputs ------------------------------------------------

  @action
  updateTitle(event) {
    this.title = event.target.value;
    this.scheduleAutosave();
  }

  @action
  selectMethod(method) {
    this.method = method;
    this.scheduleAutosave();
  }

  @action
  toggleFeedbackType(type) {
    this.feedbackTypes = this.feedbackTypes.includes(type)
      ? this.feedbackTypes.filter((t) => t !== type)
      : FEEDBACK_TYPES.filter(
          (t) => t === type || this.feedbackTypes.includes(t)
        );
    this.scheduleAutosave();
  }

  @action
  updateField(key, event) {
    this.fields = { ...this.fields, [key]: event.target.value };
    this.scheduleAutosave();
  }

  @action
  selectIntent(value) {
    this.fields = { ...this.fields, project_intent: value };
    this.scheduleAutosave();
  }

  @action
  updateLinkUrl(event) {
    this.linkUrl = event.target.value;
    this.scheduleAutosave();
  }

  // On leaving the box, so the address changes where the member can see it.
  @action
  completeLinkUrl() {
    const link = completeLink(this.linkUrl);
    if (link !== this.linkUrl) {
      this.linkUrl = link;
      this.scheduleAutosave();
    }
  }

  @action
  updateLinkDescription(event) {
    this.linkDescription = event.target.value;
    this.scheduleAutosave();
  }

  @action
  updateTags(tags) {
    this.tags = (tags || []).map((tag) =>
      typeof tag === "string" ? tag : (tag.name ?? tag.id)
    );
    this.scheduleAutosave();
  }

  @action
  setImages(next) {
    this.images = next;
    this.scheduleAutosave();
  }

  @action
  setAlternates(next) {
    this.alternates = next;
    this.scheduleAutosave();
  }

  @action
  setHang(next) {
    this.hang = next;
    this.scheduleAutosave();
  }

  // The hang's prints in the shape the wall maths and renderer use.
  get hangImages() {
    return this.images.map((entry, index) => ({
      number: String(index + 1),
      upload_id: entry.upload.id,
      url: entry.upload.url,
      width: entry.upload.width,
      height: entry.upload.height,
    }));
  }

  // What went wrong, in a line the photographer can pass on.
  describeHangFailure(error) {
    if (error?.stage === "load") {
      return i18n("npn_submissions.hang.failed_load", {
        number: (error.imageIndex ?? 0) + 1,
      });
    }
    if (error?.stage === "upload") {
      return i18n("npn_submissions.hang.failed_upload", {
        reason: error.message,
      });
    }
    return i18n("npn_submissions.hang.failed_draw", {
      reason: String(error?.message ?? error).slice(0, 140),
    });
  }

  // Draw the hang as one image and upload it, for the top of the post.
  // Skipped while media is locked (the post keeps its current image) and when
  // nothing changed since the last drawing. A failure doesn't block the
  // submission: the post falls back to the Project Overview grid.
  async prepareHangImage() {
    if (!this.showPresentation || this.imagesLocked) {
      return;
    }
    const images = this.hangImages;
    const intent = this.fields?.project_intent || null;
    const pool = this.hangPool;
    const key = JSON.stringify({ pool, hang: this.hang, intent });
    if (key === this.hangImageKey && this.hangImageUploadId) {
      return;
    }
    this.hangImageFailed = false;
    try {
      // One picture for the main order and one per proposed order, each
      // titled with its name when there's more than one to tell apart.
      const orders = resolveOrders(this.hang, intent, images);
      const uploads = [];
      for (const order of orders) {
        const prints = order.indexes.map((i) => images[i]);
        uploads.push(
          await createHangImage(
            prints,
            resolveHang(this.hang, intent, prints, pool),
            {
              coverLabel: i18n("npn_submissions.book.cover"),
              title: orders.length > 1 ? order.name : null,
            }
          )
        );
      }
      const [upload, ...extras] = uploads;
      this.hangImageUploadId = upload?.id ?? null;
      this.hangOrderImageUploadIds = extras.map((u) => u.id);
      this.hangImageKey = upload ? key : null;
    } catch (e) {
      // eslint-disable-next-line no-console
      console.warn("[npn-submissions] could not draw the hang image", e);
      this.hangImageUploadId = null;
      this.hangOrderImageUploadIds = [];
      this.hangImageKey = null;
      this.hangImageFailed = true;
      this.hangImageFailure = this.describeHangFailure(e);
      return;
    }
  }

  // --- Uploads ---------------------------------------------------------------

  @action
  handlePdf(files) {
    return this.uploads.add("pdfUpload", files);
  }

  @action
  removePdf() {
    this.pdfUpload = null;
    this.scheduleAutosave();
  }

  @action
  handleRepresentativeImage(files) {
    return this.uploads.add("representativeImage", files);
  }

  @action
  removeRepresentativeImage() {
    this.representativeImage = null;
    this.scheduleAutosave();
  }

  // --- Drafts ----------------------------------------------------------------

  @action
  loadDraft(draft) {
    return openDraft(this, draft);
  }

  // Project media in NpnLockedImages' shape: images, then alternates, then
  // the representative image of a PDF/URL project.
  get lockedImages() {
    const alternateWord = i18n("npn_submissions.form.project.alternate_word");
    return [
      ...this.images.map((entry) => ({ ...entry.upload, note: entry.note })),
      ...this.alternates.map((entry, index) => ({
        ...entry.upload,
        note: [`${alternateWord} ${index + 1}`, entry.note]
          .filter(Boolean)
          .join(": "),
      })),
      ...(this.representativeImage ? [this.representativeImage] : []),
    ];
  }

  // Fill the form from a serialized submission (a draft, or a published post
  // being edited).
  hydrate(draft) {
    this.title = draft.title || "";

    const data = draft.data || {};
    this.method = data.method || null;
    this.feedbackTypes = FEEDBACK_TYPES.filter((t) =>
      (data.feedback_types || []).includes(t)
    );
    this.tags = [...(data.tags || [])];
    this.fields = mergeSelfCritique({ ...(data.fields || {}) });
    this.linkUrl = data.link_url || "";
    this.linkDescription = data.link_description || "";
    this.hang = data.hang || null;
    this.hangImageUploadId = data.hang_image_upload_id || null;
    this.hangOrderImageUploadIds = [
      ...(data.hang_order_image_upload_ids || []),
    ];
    this.hangImageKey = null;

    this.images = (draft.images || []).map((img) => ({
      upload: {
        id: img.id,
        url: img.url,
        original_filename: img.original_filename,
        width: img.width,
        height: img.height,
      },
      note: img.note || "",
    }));
    this.alternates = (draft.alternates || []).map((img) => ({
      upload: {
        id: img.id,
        url: img.url,
        original_filename: img.original_filename,
        width: img.width,
        height: img.height,
      },
      note: img.note || "",
    }));
    this.pdfUpload = draft.pdf
      ? {
          id: draft.pdf.id,
          url: draft.pdf.url,
          original_filename: draft.pdf.original_filename,
          human_filesize: draft.pdf.human_filesize,
        }
      : null;
    this.representativeImage = draft.representative_image
      ? {
          id: draft.representative_image.id,
          url: draft.representative_image.url,
          original_filename: draft.representative_image.original_filename,
        }
      : null;

    this.attemptedSubmit = false;
    // NpnField is a controlled DEditor bound to `@value`, so reassigning
    // `this.fields` / `this.linkDescription` above seeds the editors directly
    // — no DOM write needed.
  }

  @action
  async discardDraft(draft) {
    try {
      await ajax(`/npn-submissions/drafts/${draft.id}`, { type: "DELETE" });
      if (this.draftId === draft.id) {
        this.draftId = null;
      }
      this.drafts = this.drafts.filter((d) => d.id !== draft.id);
    } catch (e) {
      popupAjaxError(e);
    }
  }

  // --- Payload / submit / preview --------------------------------------------

  buildPayload() {
    return {
      submission_type: "project",
      title: this.title,
      client_timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      data: {
        method: this.method,
        // Derived on the server from the feedback types.
        feedback_focus: null,
        feedback_types: this.chosenFeedbackTypes,
        images: this.images.map((entry) => ({
          upload_id: entry.upload.id,
          note: entry.note || "",
        })),
        alternates: this.alternates.map((entry) => ({
          upload_id: entry.upload.id,
          note: entry.note || "",
        })),
        hang: this.method === "images" ? this.hang : null,
        hang_image_upload_id:
          this.method === "images" ? this.hangImageUploadId : null,
        hang_order_image_upload_ids:
          this.method === "images" ? this.hangOrderImageUploadIds : [],
        pdf_upload_id: this.pdfUpload?.id ?? null,
        representative_image_upload_id: this.representativeImage?.id ?? null,
        link_url: completeLink(this.linkUrl),
        link_description: this.linkDescription,
        tags: this.tags,
        fields: this.fields,
      },
    };
  }

  // Manual Save Draft and autosave share the same draft record via the
  // autosaver (saveNow flushes any pending autosave and saves immediately).
  @action
  saveDraft() {
    return this.autosaver.saveNow();
  }

  // --- Start New -------------------------------------------------------------

  get showStartNew() {
    return !this.editing && (!!this.draftId || this.hasMeaningfulContent);
  }

  get startNewLabel() {
    return i18n("npn_submissions.form.drafts.start_new.project");
  }

  @action
  startNew() {
    // Confirm only when edits could be lost (pending/in-flight save or a failed
    // autosave). A fully-saved or unchanged draft resets without a prompt.
    if (
      this.autosaver.status === "failed" ||
      this.autosaver.hasPendingChanges
    ) {
      this.dialog.confirm({
        message: i18n("npn_submissions.form.drafts.start_new_confirm"),
        confirmButtonLabel:
          "npn_submissions.form.drafts.start_new_confirm_button",
        didConfirm: () => this.resetForm(),
      });
    } else {
      this.resetForm();
    }
  }

  // Reset to a blank Project Critique. The current draft is left saved on the
  // server (we only detach from it) and becomes resumable again; autosave stays
  // idle until there's meaningful content. Several project textareas
  // (description, feedback questions, intent details) are uncontrolled and stay
  // rendered, so clear their DOM values after the reset re-renders.
  resetForm() {
    this.autosaver.reset();
    this.draftId = null;
    this.title = "";
    this.method = null;
    this.feedbackTypes = [];
    this.images = [];
    this.alternates = [];
    this.hang = null;
    this.hangImageUploadId = null;
    this.hangImageKey = null;
    this.pdfUpload = null;
    this.representativeImage = null;
    this.linkUrl = "";
    this.linkDescription = "";
    this.tags = [];
    this.fields = {};
    this.attemptedSubmit = false;
    // Controlled DEditors clear when the tracked values reset above — no DOM
    // write needed.

    this.loadDrafts();
  }

  // The second half of a double click lands on the button, or on the list that
  // took its place, before anybody has read the list. So it goes nowhere.
  get justListed() {
    return performance.now() - this.listedAt < DOUBLE_CLICK_MS;
  }

  @action
  goToMissing(selector) {
    if (!this.justListed) {
      goToField(selector);
    }
  }

  // `again` when the list of what's missing was there already as the member
  // pressed the button. The list then says nothing new, so go to its first item.
  focusFirstMissing(again) {
    if (!again) {
      this.listedAt = performance.now();
    }
    const first = this.missingRequirements[0];
    if (again && !this.justListed) {
      goToField(first.selector);
    } else if (first) {
      focusFieldBySelector(first.selector);
    }
  }

  @action
  async openPreview() {
    if (this.previewing) {
      return;
    }
    const again = this.showValidationSummary;
    this.attemptedSubmit = true;
    if (!this.canSubmitClientSide) {
      this.focusFirstMissing(again);
      return;
    }

    this.previewing = true;
    const stillShown = this.autosaver.watch();
    try {
      await this.autosaver.savesDone();
      const drawn = () =>
        String([this.hangImageUploadId, this.hangOrderImageUploadIds]);
      const drawnBefore = drawn();
      await this.prepareHangImage();
      if (!stillShown()) {
        return;
      }
      if (drawn() !== drawnBefore) {
        // The draft has to name its pictures, or Discourse deletes them.
        this.scheduleAutosave();
      }
      const result = await ajax("/npn-submissions/preview", {
        type: "POST",
        contentType: "application/json",
        data: JSON.stringify(this.buildPayload()),
        ignoreUnsent: false,
      });
      if (!stillShown()) {
        return;
      }
      this.modal.show(NpnPreviewModal, {
        model: {
          title: this.title,
          cooked: result.cooked,
          markdown: result.markdown,
          tags: result.tags,
          submitDisabled: !this.editing && this.limitReached,
          submitDisabledReason:
            !this.editing && this.limitReached
              ? i18n("npn_submissions.form.daily_limit.short")
              : null,
          submitLabel: this.editing ? "npn_submissions.form.edit.save" : null,
          onSubmit: () => (stillShown() ? this.submit() : this.modal.close()),
        },
      });
    } catch (e) {
      popupAjaxError(e);
    } finally {
      this.previewing = false;
    }
  }

  @action
  async submit(event) {
    event?.preventDefault();
    // The button stays on while it works, so it can be pressed twice.
    if (this.submitting) {
      return false;
    }
    if (this.editing) {
      return this.submitEdit();
    }
    if (this.limitReached) {
      return false;
    }
    const again = this.showValidationSummary;
    this.attemptedSubmit = true;

    if (!this.canSubmitClientSide) {
      this.focusFirstMissing(again);
      return false;
    }

    return submitForm(this, () => this.prepareHangImage());
  }

  // Validate like Submit, then save over the published post (see
  // ../lib/npn-form-edit.js for the 409 "edited outside the form" prompt).
  async submitEdit(force = false) {
    const again = this.showValidationSummary;
    this.attemptedSubmit = true;
    if (!this.canSubmitClientSide) {
      this.focusFirstMissing(again);
      return false;
    }
    this.submitting = true;
    try {
      await this.prepareHangImage();
      return await saveEdit(this, force);
    } finally {
      this.submitting = false;
    }
  }

  @action
  cancelEdit() {
    this.router.transitionTo(this.editTopicUrl);
  }

  <template>
    <form class="npn-image-form npn-project-form" {{on "submit" this.submit}}>
      <header class="npn-image-form__intro">
        {{#if this.editing}}
          <NpnEditIntro @editedOutsideForm={{this.editedOutsideForm}} />
        {{else}}
          <h2>{{i18n "npn_submissions.form.project.intro.title"}}</h2>
          <p class="npn-image-form__lead">
            {{i18n "npn_submissions.form.project.intro.lead"}}
          </p>

          <NpnExpandableExample
            @summary={{i18n
              "npn_submissions.form.project.intro.guidance_summary"
            }}
          >
            <p>
              {{i18n
                "npn_submissions.form.project.intro.guidance_review_prefix"
              }}
              {{#if this.guidelinesUrl}}
                <a
                  href={{this.guidelinesUrl}}
                  target="_blank"
                  rel="noopener noreferrer"
                >{{i18n
                    "npn_submissions.form.project.intro.guidelines_link"
                  }}</a>
              {{else}}
                {{i18n "npn_submissions.form.project.intro.guidelines_link"}}
              {{/if}}.
            </p>
            <p>{{i18n
                "npn_submissions.form.project.intro.guidance_definition"
              }}</p>
            <p>
              {{i18n
                "npn_submissions.form.project.intro.guidance_recommendation"
              }}
            </p>
            <p>
              {{i18n "npn_submissions.form.project.intro.help_prefix"}}
              <a
                href="/submit?type=help"
                target="_blank"
                rel="noopener noreferrer"
              >
                {{i18n "npn_submissions.form.project.intro.help_link"}}
              </a>.
            </p>
          </NpnExpandableExample>
        {{/if}}
      </header>

      {{#if this.limitReached}}
        <div class="npn-image-form__notice" aria-live="polite">
          {{i18n "npn_submissions.form.daily_limit.notice"}}
        </div>
      {{/if}}

      <NpnDraftsFailed
        @failed={{this.draftsFailed}}
        @onRetry={{this.loadDrafts}}
      />

      {{#if this.hasDrafts}}
        <NpnDraftList
          @drafts={{this.resumableDrafts}}
          @activeDraftId={{this.draftId}}
          @onLoad={{this.loadDraft}}
          @onDiscard={{this.discardDraft}}
        />
      {{/if}}

      {{#if this.showStartNew}}
        <div class="npn-image-form__start-new">
          <DButton
            @translatedLabel={{this.startNewLabel}}
            @action={{this.startNew}}
            @icon="plus"
            class="btn-default npn-image-form__start-new-button"
          />
        </div>
      {{/if}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.your_project"}}
      </h3>

      <div
        class="npn-image-form__field
          {{if this.titleMissing 'npn-image-form__field--needs-attention'}}"
      >
        <label for="npn-project-title">
          {{i18n "npn_submissions.form.project.title_label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        <input
          id="npn-project-title"
          type="text"
          value={{this.title}}
          {{on "input" this.updateTitle}}
        />
        {{#if this.titleMissing}}
          <p class="npn-field__error" aria-live="polite">
            {{i18n "npn_submissions.form.field_required"}}
          </p>
        {{/if}}
      </div>

      {{! Single hint just before the first freeform field; not repeated on
      each NpnField. }}
      <p class="npn-field__hint">
        {{i18n "npn_submissions.form.markdown_supported"}}
      </p>

      <NpnField
        @fieldId={{this.descriptionField.fieldId}}
        @label={{this.descriptionField.label}}
        @help={{this.descriptionField.help}}
        @required={{this.descriptionField.required}}
        @error={{this.descriptionField.error}}
        @value={{this.fields.project_description}}
        @categoryId={{this.categoryId}}
        @onChange={{fn this.updateField "project_description"}}
      />

      <div
        class="npn-image-form__field
          {{if this.intentMissing 'npn-image-form__field--needs-attention'}}"
      >
        <label id="npn-project-intent-label">
          {{i18n "npn_submissions.form.project.intent_label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        <p class="npn-help">
          {{i18n "npn_submissions.form.project.intent_help"}}
        </p>
        <div
          id="npn-project-intent"
          class="npn-image-form__cards npn-project-form__intents"
          role="group"
          aria-labelledby="npn-project-intent-label"
        >
          {{! Keyed, so a card stays the same button when this list is built
            again mid-press: leaving a Markdown box reports a change. }}
          {{#each this.intentCards key="id" as |card|}}
            <button
              type="button"
              class="npn-card {{if card.selected 'is-selected'}}"
              aria-pressed={{if card.selected "true" "false"}}
              {{on "click" (fn this.selectIntent card.id)}}
            >
              <span class="npn-card__title">{{card.title}}</span>
            </button>
          {{/each}}
        </div>
        {{#if this.intentMissing}}
          <p class="npn-field__error" aria-live="polite">
            {{i18n "npn_submissions.form.field_required"}}
          </p>
        {{/if}}
      </div>

      {{#if this.intentValue}}
        <NpnField
          @fieldId="npn-field-project_intent_details"
          @label={{i18n "npn_submissions.form.project.intent_details_label"}}
          @help={{i18n "npn_submissions.form.project.intent_details_help"}}
          @value={{this.fields.project_intent_details}}
          @categoryId={{this.categoryId}}
          @onChange={{fn this.updateField "project_intent_details"}}
        />
      {{/if}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.the_work"}}
      </h3>

      {{#if this.imagesLocked}}
        <div id="npn-project-media" class="npn-image-form__field">
          <label>{{i18n
              "npn_submissions.form.edit.project_media_label"
            }}</label>
          <NpnLockedImages
            @images={{this.lockedImages}}
            @noticeKey="npn_submissions.form.edit.project_media_locked"
          />
          {{#if this.pdfUpload}}
            <p class="npn-project-form__pdf-name">{{this.pdfFileLabel}}</p>
          {{/if}}
          {{#if (eq this.method "url")}}
            <p class="npn-project-form__locked-link">
              <a
                href={{this.linkUrl}}
                target="_blank"
                rel="noopener noreferrer"
              >{{this.linkUrl}}</a>
            </p>
          {{/if}}
        </div>
      {{else}}
        <div
          class="npn-image-form__field
            {{if this.methodMissing 'npn-image-form__field--needs-attention'}}"
        >
          <label id="npn-project-method-label">
            {{i18n "npn_submissions.form.project.method_label"}}
            <span class="npn-required">{{i18n
                "npn_submissions.form.required"
              }}</span>
          </label>
          <div
            id="npn-project-method"
            class="npn-image-form__cards"
            role="group"
            aria-labelledby="npn-project-method-label"
          >
            {{#each this.methodCards as |card|}}
              <button
                type="button"
                class="npn-card {{if (eq this.method card.id) 'is-selected'}}"
                aria-pressed={{if (eq this.method card.id) "true" "false"}}
                {{on "click" (fn this.selectMethod card.id)}}
              >
                <span class="npn-card__title">{{card.title}}</span>
                <span class="npn-card__desc">{{card.description}}</span>
              </button>
            {{/each}}
          </div>
          {{#if this.methodMissing}}
            <p class="npn-field__error" aria-live="polite">
              {{i18n "npn_submissions.form.field_required"}}
            </p>
          {{/if}}
        </div>

        {{#if this.method}}
          <div
            id="npn-project-media"
            class="npn-image-form__field
              {{if this.mediaMissing 'npn-image-form__field--needs-attention'}}"
          >
            {{#if (eq this.method "images")}}
              <label>{{i18n
                  "npn_submissions.form.project.media.images_label"
                }}</label>
              <p class="npn-help">
                {{i18n
                  "npn_submissions.form.project.media.images_help"
                  min=this.minImages
                  max=this.maxImages
                }}
              </p>
              <NpnImageList
                @images={{this.images}}
                @onChange={{this.setImages}}
                @uploads={{this.uploads}}
                @place="images"
                @wholeForm={{true}}
                @maxImages={{this.maxImages}}
                @uploadLabel={{i18n "npn_submissions.form.upload.images"}}
                @addMoreLabel={{i18n
                  "npn_submissions.form.upload.project_add_more"
                }}
                @addMoreHelp={{i18n
                  "npn_submissions.form.upload.project_add_more_help"
                }}
                @enableNotes={{true}}
                @noteLabel={{i18n
                  "npn_submissions.form.project.media.image_note_label"
                }}
                @notePlaceholder={{i18n
                  "npn_submissions.form.project.media.image_note"
                }}
                @badge="number"
                @numberLabel={{i18n "npn_submissions.form.project.image_word"}}
                @showLargeImageWarning={{true}}
              />
              {{#if this.belowRecommendedImages}}
                <p class="npn-image-form__prompt" aria-live="polite">
                  {{i18n
                    "npn_submissions.form.project.media.below_recommended"
                    min=this.minImages
                    max=this.maxImages
                  }}
                </p>
              {{/if}}

              <h3 class="npn-project-form__alt-heading">
                {{i18n "npn_submissions.form.project.alternates.heading"}}
              </h3>
              <p class="npn-help">
                {{i18n "npn_submissions.form.project.alternates.help"}}
              </p>
              <NpnImageList
                @images={{this.alternates}}
                @onChange={{this.setAlternates}}
                @uploads={{this.uploads}}
                @place="alternates"
                @maxImages={{this.maxAlternates}}
                @uploadLabel={{i18n
                  "npn_submissions.form.project.alternates.add"
                }}
                @badge="number"
                @numberLabel={{i18n
                  "npn_submissions.form.project.alternate_word"
                }}
                @showLargeImageWarning={{true}}
              />
            {{else if (eq this.method "pdf")}}
              <label>{{i18n
                  "npn_submissions.form.project.media.pdf_label"
                }}</label>
              <p class="npn-help">{{i18n
                  "npn_submissions.form.project.media.pdf_help"
                }}</p>
              {{#if this.pdfUpload}}
                <div class="npn-project-form__pdf">
                  <span
                    class="npn-project-form__pdf-name"
                  >{{this.pdfFileLabel}}</span>
                  <DButton
                    @icon="trash-can"
                    @action={{this.removePdf}}
                    @title="npn_submissions.form.project.media.pdf_remove"
                    @ariaLabel="npn_submissions.form.project.media.pdf_remove"
                    class="btn-flat"
                  />
                </div>
              {{else}}
                <NpnUploadZone
                  id="npn-project-pdf"
                  @accept="application/pdf,.pdf"
                  @disabled={{this.uploading}}
                  @label={{i18n "npn_submissions.form.project.media.pdf_add"}}
                  @onFiles={{this.handlePdf}}
                />
              {{/if}}
              {{#if this.pdfMissing}}
                <p class="npn-field__error" aria-live="polite">
                  {{i18n "npn_submissions.form.project.media.pdf_missing"}}
                </p>
              {{/if}}
              {{#if this.uploading}}
                <p class="npn-image-form__uploading">
                  {{i18n "npn_submissions.form.uploading"}}
                </p>
              {{/if}}
            {{else if (eq this.method "url")}}
              <label for="npn-project-url">
                {{i18n "npn_submissions.form.project.media.url_label"}}
              </label>
              <input
                id="npn-project-url"
                type="url"
                value={{this.linkUrl}}
                placeholder="https://"
                {{on "input" this.updateLinkUrl}}
                {{on "change" this.completeLinkUrl}}
              />
              {{#if this.linkError}}
                <p class="npn-field__error" aria-live="polite">
                  {{this.linkError}}
                </p>
              {{/if}}
              {{! Use NpnField so this freeform description inherits the same
            @mention autocomplete + Insert link affordance as the main project
            text fields. The label and help text are unchanged. }}
              <NpnField
                @fieldId="npn-project-url-desc"
                @label={{i18n
                  "npn_submissions.form.project.media.url_desc_label"
                }}
                @help={{i18n
                  "npn_submissions.form.project.media.url_desc_help"
                }}
                @value={{this.linkDescription}}
                @categoryId={{this.categoryId}}
                @onChange={{this.updateLinkDescription}}
              />
            {{/if}}

            {{#if this.needsRepresentativeImage}}
              <label>
                {{i18n "npn_submissions.form.project.media.rep_label"}}
                <span class="npn-required">{{i18n
                    "npn_submissions.form.required"
                  }}</span>
              </label>
              <p class="npn-help">
                {{i18n "npn_submissions.form.project.media.rep_help"}}
              </p>
              <p class="npn-help">
                {{i18n "npn_submissions.form.project.media.rep_help_secondary"}}
              </p>
              {{#if this.representativeImage}}
                <div class="npn-image-form__image-row">
                  <div class="npn-image-form__thumb">
                    <img
                      src={{this.representativeImage.url}}
                      alt={{this.representativeImage.original_filename}}
                    />
                  </div>
                  <DButton
                    @icon="trash-can"
                    @action={{this.removeRepresentativeImage}}
                    @title="npn_submissions.form.images.remove"
                    @ariaLabel="npn_submissions.form.images.remove"
                    class="btn-flat"
                  />
                  <NpnLargeImageWarning
                    @filesize={{this.representativeImage.sent_filesize}}
                  />
                </div>
              {{else}}
                <NpnUploadZone
                  id="npn-project-representative-image"
                  @accept={{(photoAccept)}}
                  @disabled={{this.uploading}}
                  @label={{i18n "npn_submissions.form.project.media.rep_add"}}
                  @warnLarge={{true}}
                  @wholeForm={{this.oneMediaBox}}
                  @onFiles={{this.handleRepresentativeImage}}
                />
              {{/if}}
              {{#if this.representativeImageMissing}}
                <p class="npn-field__error" aria-live="polite">
                  {{i18n "npn_submissions.form.project.media.rep_missing"}}
                </p>
              {{/if}}
            {{else if this.mediaMissing}}
              <p class="npn-field__error" aria-live="polite">
                {{i18n "npn_submissions.form.field_required"}}
              </p>
            {{/if}}
          </div>
        {{/if}}
      {{/if}}

      {{#if this.showPresentation}}
        <h3 class="npn-form-section">{{this.presentationHeading}}</h3>
        <div id="npn-project-hang" class="npn-image-form__field">
          <p class="npn-help">{{this.presentationHelp}}</p>
          {{#if this.presentationEditable}}
            <NpnHangEditor
              @images={{this.images}}
              @hang={{this.hang}}
              @intent={{this.intentValue}}
              @alternates={{this.hangAlternates}}
              @allowOrders={{true}}
              @onChange={{this.setHang}}
              @disabled={{this.imagesLocked}}
            />
          {{else if this.presentationPreview}}
            <NpnHangWall
              @images={{this.hangImages}}
              @hang={{this.previewHang}}
              @onPrint={{this.noop}}
            />
          {{/if}}
          {{#if this.hangImageFailed}}
            <p class="npn-field__error" role="alert">
              {{i18n "npn_submissions.hang.image_failed"}}
              {{this.hangImageFailure}}
            </p>
          {{/if}}
        </div>
      {{/if}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.feedback"}}
      </h3>

      <div
        class="npn-image-form__field
          {{if
            this.feedbackTypesMissing
            'npn-image-form__field--needs-attention'
          }}"
      >
        <label id="npn-project-feedback-types-label">
          {{i18n "npn_submissions.form.project.feedback_types_label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        <p class="npn-help">
          {{i18n "npn_submissions.form.project.feedback_types_help"}}
        </p>
        <div
          id="npn-project-feedback-types"
          class="npn-image-form__cards"
          role="group"
          aria-labelledby="npn-project-feedback-types-label"
        >
          {{#each this.feedbackTypeCards key="id" as |card|}}
            <button
              type="button"
              class="npn-card {{if card.selected 'is-selected'}}"
              aria-pressed={{if card.selected "true" "false"}}
              {{on "click" (fn this.toggleFeedbackType card.id)}}
            >
              <span class="npn-card__title">{{card.title}}</span>
              <span class="npn-card__desc">{{card.description}}</span>
            </button>
          {{/each}}
        </div>
        {{#if this.feedbackTypesMissing}}
          <p class="npn-field__error" aria-live="polite">
            {{i18n "npn_submissions.form.project.feedback_types_required"}}
          </p>
        {{/if}}
      </div>

      {{#each this.postFocusFields key="key" as |field|}}
        <NpnField
          @fieldId={{field.fieldId}}
          @label={{field.label}}
          @help={{field.help}}
          @required={{field.required}}
          @examples={{field.examples}}
          @error={{field.error}}
          @value={{get this.fields field.key}}
          @categoryId={{this.categoryId}}
          @onChange={{fn this.updateField field.key}}
        />
      {{/each}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.review"}}
      </h3>

      <div
        class="npn-image-form__field
          {{if this.tagsMissing 'npn-image-form__field--needs-attention'}}"
      >
        <label>
          {{i18n "npn_submissions.form.tags_label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        <div id="npn-project-tags">
          {{! See npn-image-form.gjs / npn-tag-*.gjs — tag-aware chooser
          subclasses route through `dDiscourseTag` so the Tag Icons theme
          component's renderer applies to the chooser. }}
          {{#if this.tagsConstrained}}
            <NpnTagMultiSelect
              @value={{this.tags}}
              @content={{this.allowedTagContent}}
              @onChange={{this.updateTags}}
              @options={{hash filterable=true}}
            />
          {{else}}
            <NpnTagChooser
              @tags={{this.tags}}
              @onChange={{this.updateTags}}
              @options={{hash allowAny=false}}
            />
          {{/if}}
        </div>
        {{#if this.tagsMissing}}
          <p class="npn-field__error" aria-live="polite">
            {{i18n "npn_submissions.form.field_required"}}
          </p>
        {{/if}}
      </div>

      {{#if this.showValidationSummary}}
        <div class="npn-image-form__validation" aria-live="assertive">
          <p>{{i18n "npn_submissions.form.validation.heading"}}</p>
          <ul>
            {{#each this.missingRequirements key="label" as |req|}}
              <li>
                <button
                  type="button"
                  class="npn-image-form__validation-link"
                  {{on "click" (fn this.goToMissing req.selector)}}
                >{{req.label}}</button>
              </li>
            {{/each}}
          </ul>
        </div>
      {{/if}}

      {{! Daily-limit reminder sits directly above the actions so it's visible
      the moment the user reaches the buttons (no need to scroll back up to the
      top-of-form notice). }}
      {{#if this.limitReached}}
        <p class="npn-image-form__notice-inline" role="alert">
          {{i18n "npn_submissions.form.daily_limit.short"}}
        </p>
      {{/if}}

      <div class="npn-image-form__actions">
        {{#if this.editing}}
          <DButton
            @label="npn_submissions.form.edit.cancel"
            @action={{this.cancelEdit}}
            @disabled={{this.submitting}}
            class="btn-default"
          />
        {{else}}
          <NpnWorkingButton
            @label="npn_submissions.form.save_draft"
            @action={{this.saveDraft}}
            @disabled={{this.busy}}
            @working={{this.autosaver.savingNow}}
            class="btn-default"
          />
        {{/if}}
        <NpnWorkingButton
          @label="npn_submissions.form.preview.button"
          @action={{this.openPreview}}
          @disabled={{this.busy}}
          @working={{this.previewing}}
          class="btn-default"
        />
        <NpnWorkingButton
          @label={{if
            this.editing
            "npn_submissions.form.edit.save"
            "npn_submissions.form.project.submit"
          }}
          @action={{this.submit}}
          @disabled={{this.submitDisabled}}
          @working={{this.submitting}}
          class="btn-primary"
        />
      </div>

      {{#unless this.editing}}
        <NpnAutosaveStatus @autosaver={{this.autosaver}} />
        <p class="npn-help npn-image-form__draft-return-hint">
          {{i18n "npn_submissions.form.drafts.return_hint"}}
        </p>
      {{/unless}}
    </form>
  </template>
}

// "What's working / could be improved" (self_critique) was merged into
// Questions for critics (feedback_requested). Older drafts and posts being
// edited bring their self-critique text into that one box.
function mergeSelfCritique(fields) {
  const self = (fields.self_critique || "").trim();
  if (!self) {
    return fields;
  }
  const asked = (fields.feedback_requested || "").trim();
  const merged = asked ? `${self}\n\n${asked}` : self;
  const { self_critique, ...rest } = fields; // eslint-disable-line no-unused-vars
  return { ...rest, feedback_requested: merged };
}
