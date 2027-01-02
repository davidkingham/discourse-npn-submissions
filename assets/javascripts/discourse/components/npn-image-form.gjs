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
import { i18n } from "discourse-i18n";
import NpnDraftAutosaver from "../lib/npn-draft-autosaver";
import { listDrafts } from "../lib/npn-draft-requests";
import NpnDraftUploads, { placeForOne } from "../lib/npn-draft-uploads";
import { extractPhotoMetadata } from "../lib/npn-exif";
import {
  DOUBLE_CLICK_MS,
  focusFieldBySelector,
  goToField,
} from "../lib/npn-focus-field";
import { rememberImageForm } from "../lib/npn-form-choice";
import { saveEdit, startEditing } from "../lib/npn-form-edit";
import {
  forgetCode,
  photographFromLightroom,
  tagsForKeywords,
} from "../lib/npn-lightroom";
import { openDraft, settleDraft, showDraft } from "../lib/npn-open-draft";
import { submitForm } from "../lib/npn-submit";
import { mainUploadId, pendingSuggestions } from "../lib/npn-tag-suggestions";
import NpnAutosaveStatus from "./npn-autosave-status";
import NpnDraftList from "./npn-draft-list";
import NpnDraftsFailed from "./npn-drafts-failed";
import NpnExpandableExample from "./npn-expandable-example";
import NpnField from "./npn-field";
import NpnImageList from "./npn-image-list";
import NpnLightroomNotice from "./npn-lightroom-notice";
import NpnLockedImages from "./npn-locked-images";
import NpnPreviewModal from "./npn-preview-modal";
import NpnRawFileField from "./npn-raw-file-field";
import NpnTagChooser from "./npn-tag-chooser";
import NpnTagMultiSelect from "./npn-tag-multi-select";
import NpnTagSuggestions from "./npn-tag-suggestions";
import NpnWeeklyChallengePanel from "./npn-weekly-challenge-panel";
import NpnWorkingButton from "./npn-working-button";

const STYLES = ["standard", "in_depth", "reaction"];
const FOCUSES = ["artistic", "technical", "both"];

// "Feedback lenses" for the feedback-request fields. Clicking a chip opens an
// inline panel with a reflective question; the textarea is never written to
// automatically. Keys map to i18n entries under form.chips.<focus>.<key>.
//
// Deliberately scoped to reviewer-facing feedback areas. Questions about the
// poster's own intent (e.g. "Why this image?") used to live here as a
// reflective-only chip variant, but they belong to the photographer's
// thinking, not the reviewers' — so they're now a separate, optional
// Creative Intent field in the In-Depth flow.
const FOCUS_CHIP_KEYS = {
  artistic: [
    "mood_feeling",
    "composition",
    "visual_flow",
    "distractions",
    "simplification",
  ],
  technical: [
    "sharpness_focus",
    "exposure",
    "processing",
    "color",
    "tonal_balance",
    "technical_choices",
  ],
  both: [
    "mood_processing",
    "composition_distractions",
    "color_feeling",
    "technical_choices_expression",
    "overall_strength",
    "unresolved",
  ],
};

export default class NpnImageForm extends Component {
  @service a11y;
  @service router;
  @service siteSettings;
  @service modal;
  @service dialog;

  @tracked title = "";
  @tracked selectedStyle = null;
  @tracked selectedFocus = null;
  // Ordered list of { upload, note }. The first entry is the main image.
  // Editing (upload, reorder, notes) is handled by NpnImageList.
  @tracked images = [];
  // Optional EXIF/metadata screenshot tied to Technical Details.
  @tracked metadataScreenshot = null;
  // The unedited raw file behind the main photograph, what was changed and why,
  // and how the two are compared (null goes by their shape). It never goes into
  // the post's text. See NpnRawFileField.
  @tracked rawFile = null;
  @tracked rawFileNote = "";
  @tracked rawFileCompare = null;
  // Formatted, safe EXIF read client-side from each uploaded image, keyed by
  // upload id: { [uploadId]: "Camera: …\nLens: …" }. Keying by id keeps metadata
  // tied to the right image across reorder/removal. Combined and labeled into a
  // single offer via the `photoMetadata` getter; never auto-inserted.
  @tracked photoMetadataById = {};
  // True once we've attempted EXIF extraction on at least one image, so we can
  // show a calm "no metadata found" hint only after an image exists (not before).
  @tracked photoMetadataChecked = false;
  // True once the user has inserted the photo metadata, so the helper switches to
  // an "added" state (instead of disappearing, which would make the UI jump).
  @tracked photoMetadataUsed = false;
  @tracked tags = [];
  // Whether other members may post processing examples (a downloaded, edited
  // version) as part of their critique. Allowed by default; the photographer
  // can opt out. Saved as the npn_processing_examples_allowed topic custom
  // field and read by discourse-npn-critique-reply.
  @tracked processingExamplesAllowed = true;
  // When a descriptive tag group is configured, selection is limited to its
  // tags (loaded on init); otherwise the normal tag chooser is used.
  @tracked tagsConstrained = false;
  @tracked allowedTags = [];
  // Tags a vision model suggested for the main photograph (see
  // suggestTagsForMainImage). Only offered; the member taps to apply.
  @tracked suggestedTags = [];
  @tracked suggestingTags = false;
  @tracked fields = {};
  @tracked draftId = null;
  // "image" or "weekly_challenge". A context flag, not a separate form: weekly
  // challenge reuses this whole component and only differs by intro copy, the
  // weekly panel, and the auto-applied weekly tag (added server-side). Set from
  // @submissionType, and re-derived from a draft when one is loaded.
  @tracked submissionType;
  // { min, max } when the Weekly Challenge asks for a set of images (the
  // year-end challenge, say), else null. From the current challenge for a new
  // entry, or from the edit state for a published one (it keeps the challenge
  // it was made under). Only used while isWeeklyChallenge.
  @tracked challengeImageLimits = null;
  // True in a week with no Weekly Challenge (a holiday break). A Weekly
  // Challenge link then opens the normal Image for Critique form, and the
  // weekly panel says there's no challenge this week.
  @tracked betweenChallenges = false;
  @tracked openedAsWeekly = false;
  // The user's saved drafts for this submission type, so they can resume one.
  @tracked drafts = [];
  // The list couldn't be loaded, so it says nothing about what is saved.
  @tracked draftsFailed = false;
  // "waiting" or "failed" while a photograph comes from Lightroom, else null.
  @tracked lightroomState = null;
  @tracked submitting = false;
  @tracked previewing = false;
  // True when the user has already used their daily critique submission. Drafts
  // and preview stay available; only the final submit is blocked.
  @tracked limitReached = false;
  // Set once the user attempts to submit, so guidance prompts escalate from
  // "neither selected, stay quiet" to "you need to choose these".
  @tracked attemptedSubmit = false;
  // When a press on Submit or Preview last brought up the list of what is missing.
  listedAt = 0;
  // The upload the current suggestions are for, so each photograph is only
  // looked at once and a late answer for a replaced photograph is dropped.
  tagSuggestionsUploadId = null;
  // Edit-with-form mode: the form was opened from a published post
  // (/submit?edit=<id>) and saves back over it instead of creating a topic.
  editing = false;
  // Someone else has replied, so the images are shown read-only (critiques
  // refer to them); a new image goes through "Share a Revised Version".
  imagesLocked = false;
  // The post was changed outside the form since it was last saved from it;
  // saving asks before overwriting those changes.
  editedOutsideForm = false;
  editSubmissionId = null;
  editTopicUrl = null;

  // The files on their way to this form's draft. See npn-draft-uploads.js.
  uploads = new NpnDraftUploads(this, {
    images: {
      draftKey: "images",
      entries: () => this.images,
      change: (next) => this.setImages(next),
      max: () => this.maxImages,
      added: (upload, file) => this.captureImageMetadata(upload, file),
    },
    metadataScreenshot: placeForOne(
      this,
      "metadataScreenshot",
      "metadata_screenshot_upload_id"
    ),
    rawFile: placeForOne(this, "rawFile", "raw_file_upload_id"),
  });

  constructor() {
    super(...arguments);
    this.submissionType = this.args.submissionType ?? "image";
    this.openedAsWeekly = this.submissionType === "weekly_challenge";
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
      this.challengeImageLimits = this.args.editState.image_limits || null;
      this.hydrate(this.args.editState.submission);
    } else {
      this.loadDrafts();
      this.loadDailyLimit();
      this.loadChallengeInfo();
    }
    this.descriptiveTagsLoaded = this.loadDescriptiveTags();
    if (this.args.lightroomCode && !this.editing) {
      this.receiveFromLightroom(this.args.lightroomCode);
    }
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
      parseInt(this.siteSettings.npn_submissions_critique_category_id, 10) ||
      null
    );
  }

  // Autosave begins only once there's something worth keeping.
  get hasMeaningfulContent() {
    return (
      this.title.trim().length > 0 ||
      this.images.length > 0 ||
      this.tags.length > 0 ||
      !!this.selectedStyle ||
      !!this.selectedFocus ||
      !!this.metadataScreenshot ||
      this.hasRawFileContent ||
      Object.values(this.fields).some((v) => (v || "").trim().length > 0)
    );
  }

  get hasRawFileContent() {
    return !!this.rawFile || this.rawFileNote.trim().length > 0;
  }

  // A set of images has no one finished photograph to compare with.
  get offersRawFile() {
    return !this.imageSet;
  }

  get uploadingRawFile() {
    return this.uploads.isBusy("rawFile");
  }

  get finishedUpload() {
    return this.images[0]?.upload;
  }

  // Not "missing", but it can't be posted like this either.
  get rawFileIsFinished() {
    return (
      this.offersRawFile &&
      !!this.rawFile &&
      this.rawFile.id === this.finishedUpload?.id
    );
  }

  get uploading() {
    return this.uploads.any;
  }

  scheduleAutosave() {
    this.autosaver.schedule();
  }

  // If admins constrained descriptive tags to a tag group, fetch the allowed
  // tags so the chooser only offers those. Non-blocking: on failure we fall
  // back to the normal tag chooser.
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

  // "Send to NPN" in Lightroom opened this form. Its photograph goes the way of
  // one that the member chooses here. What they typed meanwhile stays.
  async receiveFromLightroom(code) {
    this.lightroomState = "waiting";
    try {
      const sent = await photographFromLightroom(code, () => this.isDestroying);
      if (!sent || this.isDestroying) {
        return;
      }
      if (sent.title && !this.title.trim()) {
        this.title = sent.title;
      }
      await this.uploads.add("images", [sent.file]);
      await this.descriptiveTagsLoaded;
      if (this.isDestroying) {
        return;
      }
      const tags = tagsForKeywords(sent.keywords, this.allowedTags);
      if (tags.length && !this.tags.length) {
        this.updateTags(tags);
      }
      this.lightroomState = null;
      forgetCode();
    } catch {
      if (!this.isDestroying) {
        this.lightroomState = "failed";
        forgetCode();
      }
    }
  }

  // select-kit MultiSelect content (id == name so selected values are tag names).
  get allowedTagContent() {
    return this.allowedTags.map((name) => ({ id: name, name }));
  }

  get isWeeklyChallenge() {
    return this.submissionType === "weekly_challenge";
  }

  // Intro copy varies by entry point; everything else is shared.
  get introTitle() {
    if (this.editing) {
      return i18n("npn_submissions.form.edit.title");
    }
    return i18n(`npn_submissions.form.intro.${this.submissionType}.title`);
  }

  get introLead() {
    if (this.editing) {
      return i18n("npn_submissions.form.edit.lead");
    }
    return i18n(`npn_submissions.form.intro.${this.submissionType}.lead`);
  }

  // The images in NpnLockedImages' shape (shown read-only once others reply).
  get lockedImages() {
    return this.images.map((entry) => ({ ...entry.upload, note: entry.note }));
  }

  // The panel shows the CURRENT challenge; an edited post keeps the one it was
  // published under, so the panel would only mislead.
  get showWeeklyPanel() {
    if (this.editing) {
      return false;
    }
    return (
      this.isWeeklyChallenge || (this.betweenChallenges && this.openedAsWeekly)
    );
  }

  // Drafts the user could resume — excludes the one they're actively editing, so
  // the panel doesn't pop in (and jump the layout) when autosave creates it.
  get resumableDrafts() {
    return this.drafts.filter((draft) => draft.id !== this.draftId);
  }

  get hasDrafts() {
    return this.resumableDrafts.length > 0;
  }

  // Fetch the user's saved image drafts so they can resume one. Each draft gets
  // a display label (the image title, or a dated fallback when untitled).
  @action
  async loadDrafts() {
    this.draftsFailed = !(await listDrafts(async (saved) => {
      const drafts = saved
        .filter((draft) => this.listsDraftType(draft.submission_type))
        .map((draft) => ({ ...draft, label: this.draftLabel(draft) }));
      // First, since the list starts folded only when a draft is open by then.
      await this.resumeRequestedDraft(drafts);
      this.drafts = drafts;
    }));
  }

  // The Weekly Challenge form also lists Image for Critique drafts. A draft
  // started from it in a week with no challenge was saved as one, and it has to
  // be found again once the challenge is open.
  listsDraftType(type) {
    return (
      type === this.submissionType || (this.openedAsWeekly && type === "image")
    );
  }

  // Check the daily limit (browser-timezone aware) when the form opens, so we
  // can warn before the user fills everything in. Failure is non-blocking.
  // Fetched for every new image post, since a resumed draft can switch the form
  // to the Weekly Challenge. Any failure leaves the normal one-photograph rules.
  async loadChallengeInfo() {
    try {
      const result = await ajax("/npn-submissions/weekly-challenge");
      this.challengeImageLimits = result.challenge?.image_limits || null;
      this.betweenChallenges = !!result.between_challenges;
      if (!this.isDestroying) {
        this.leaveWeeklyIfNoChallenge();
      }
    } catch {
      this.challengeImageLimits = null;
    }
  }

  // With no challenge this week, a new entry posts as Image for Critique.
  leaveWeeklyIfNoChallenge() {
    if (
      this.betweenChallenges &&
      !this.editing &&
      this.submissionType === "weekly_challenge"
    ) {
      this.submissionType = "image";
      this.openedAsWeekly = true;
      // For a member who has the page read aloud, and heard the old heading.
      this.a11y.announce(this.introTitle);
    }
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

  // Switching between the classic and photo-first forms carries the draft
  // across (/submit?…&draft=<id>), so nothing typed so far is lost.
  async resumeRequestedDraft(drafts) {
    const id = parseInt(this.args.resumeDraftId, 10);
    if (!id || this.draftId || this.resumedRequestedDraft) {
      return;
    }
    // Once only, or "Start New" would fill the form with it again.
    this.resumedRequestedDraft = true;
    const draft = drafts.find((d) => d.id === id);
    if (draft) {
      // Straight from the list, which is as new as it gets.
      await showDraft(this, draft);
    }
  }

  // From here the "other form" is the photo-first one.
  get otherFormName() {
    return "new";
  }

  // Null when the photo-first form is switched off, or while editing a post
  // (a post is edited in the form that made it).
  get otherFormUrl() {
    if (
      this.editing ||
      !this.siteSettings.npn_submissions_new_image_form_enabled
    ) {
      return null;
    }
    return `/submit?type=${this.submissionType}&form=${this.otherFormName}`;
  }

  // Save what's been started, then open the other form on the same draft.
  @action
  async switchForm(event) {
    event?.preventDefault();
    const url = this.otherFormUrl;
    // Saved again even if nothing changed: the draft may have been discarded in
    // another tab, or be of another type by now.
    this.autosaver.schedule();
    if (!(await settleDraft(this))) {
      return;
    }
    // The member's own choice sticks, so they aren't sent back to the site's
    // default form on their next visit.
    rememberImageForm(this.otherFormName);
    this.autosaver.handOver();
    const draft = this.draftId ? `&draft=${this.draftId}` : "";
    // The other form goes on waiting.
    const lightroom =
      this.lightroomState === "waiting"
        ? `&lightroom=${this.args.lightroomCode}`
        : "";
    this.router.transitionTo(`${url}${draft}${lightroom}`);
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

  // Rehydrate the whole form from a saved draft. Subsequent saves update it.
  @action
  loadDraft(draft) {
    return openDraft(this, draft);
  }

  // Fill the form from a serialized submission (a draft, or a published post
  // being edited).
  hydrate(draft) {
    // Reopen in the draft's own mode (e.g. a Weekly Challenge draft restores
    // weekly mode so the weekly tag is applied on submit).
    // An Image for Critique draft opened from the Weekly Challenge form becomes
    // an entry (see listsDraftType), unless there is no challenge this week.
    const critiqueIntoWeekly =
      this.openedAsWeekly && draft.submission_type === "image";
    this.submissionType = critiqueIntoWeekly
      ? "weekly_challenge"
      : draft.submission_type || this.submissionType;
    this.leaveWeeklyIfNoChallenge();
    this.title = draft.title || "";
    this.selectedStyle = draft.critique_style || null;

    const data = draft.data || {};
    this.selectedFocus = data.feedback_focus || null;
    // Restore the opt-out; a draft that predates the field (undefined) keeps
    // the allowed-by-default state. Only an explicit false unchecks it.
    this.processingExamplesAllowed = data.processing_examples_allowed !== false;
    this.tags = [...(data.tags || [])];
    this.fields = { ...(data.fields || {}) };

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

    this.metadataScreenshot = draft.metadata_screenshot
      ? {
          id: draft.metadata_screenshot.id,
          url: draft.metadata_screenshot.url,
          original_filename: draft.metadata_screenshot.original_filename,
        }
      : null;

    this.rawFile = draft.raw_file || null;
    this.rawFileNote = data.raw_file_note || "";
    this.rawFileCompare = data.raw_file_compare || null;

    // A resumed draft only has the stored (EXIF-stripped) uploads, not the
    // original files, so there's no photo metadata to offer.
    this.photoMetadataById = {};
    this.photoMetadataChecked = false;
    this.photoMetadataUsed = false;

    this.attemptedSubmit = false;
    // NpnField is a controlled DEditor bound to `@value`, so reassigning
    // `this.fields` above seeds the editors directly — no DOM write needed.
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

  get styleCards() {
    return STYLES.map((id) => ({
      id,
      title: i18n(`npn_submissions.form.styles.${id}.title`),
      description: i18n(`npn_submissions.form.styles.${id}.description`),
    }));
  }

  get focusCards() {
    return FOCUSES.map((id) => ({
      id,
      title: i18n(`npn_submissions.form.focuses.${id}.title`),
      description: i18n(`npn_submissions.form.focuses.${id}.description`),
    }));
  }

  // Neutral nudge shown under feedback-request fields when no focus is
  // selected yet. Once a focus is chosen the chips appear below the field and
  // this returns null (no per-focus example block — the chips do that work).
  get feedbackExampleProps() {
    if (this.selectedFocus) {
      return null;
    }
    return { neutral: i18n("npn_submissions.form.examples.feedback.neutral") };
  }

  // Prompt chips for feedback-request fields, tailored to the selected focus.
  // Null until a focus is chosen, so no chips appear. Each chip carries:
  //   - `key`: stable id so the chip component can track which panel is open
  //     across re-renders (and so a focus change collapses a removed key);
  //   - `label`: short button text;
  //   - `prompt`: a reflective question written TO the poster (shown inside
  //     the open panel as guidance — never inserted into the textarea);
  //   - `suggested`: a sentence written FROM the poster's point of view that
  //     they'd actually ask reviewers — the only string that's ever inserted,
  //     and only when the user explicitly opts in via the panel's action.
  get focusChips() {
    const focus = this.selectedFocus;
    if (!focus) {
      return null;
    }
    return (FOCUS_CHIP_KEYS[focus] || []).map((key) => ({
      key,
      label: i18n(`npn_submissions.form.chips.${focus}.${key}.label`),
      prompt: i18n(`npn_submissions.form.chips.${focus}.${key}.prompt`),
      suggested: i18n(`npn_submissions.form.chips.${focus}.${key}.suggested`),
    }));
  }

  get critiqueGuideUrl() {
    return this.siteSettings.npn_submissions_critique_guide_url;
  }

  get exportGuideUrl() {
    return this.siteSettings.npn_submissions_export_guide_url;
  }

  get downsampleThreshold() {
    return (
      parseInt(this.siteSettings.npn_submissions_downsample_threshold_mb, 10) ||
      3
    );
  }

  // The image-set limits when this is an entry to a challenge that asks for a
  // set of images, else null. In a set every image is equal: no "Main" badge
  // and no "variation or comparison" wording.
  get imageSet() {
    return this.isWeeklyChallenge ? this.challengeImageLimits : null;
  }

  get maxImages() {
    if (this.imageSet) {
      return this.imageSet.max;
    }
    return (
      parseInt(this.siteSettings.npn_submissions_max_single_images, 10) || 1
    );
  }

  get minImages() {
    return this.imageSet?.min || 1;
  }

  get tooFewImages() {
    return this.images.length < this.minImages;
  }

  get imagesPrompt() {
    return this.imageSet
      ? i18n("npn_submissions.form.image_set.prompt", {
          min: this.imageSet.min,
        })
      : i18n("npn_submissions.form.prompts.add_image");
  }

  get imagesBadge() {
    return this.imageSet ? "number" : "main";
  }

  get imagesHelp() {
    return this.imageSet
      ? i18n("npn_submissions.form.image_set.help", {
          min: this.imageSet.min,
          max: this.imageSet.max,
        })
      : i18n("npn_submissions.form.images.help");
  }

  get imagesAddMoreLabel() {
    return this.imageSet
      ? i18n("npn_submissions.form.image_set.add_more")
      : i18n("npn_submissions.form.upload.images_add_more");
  }

  get imagesAddMoreHelp() {
    return this.imageSet
      ? i18n("npn_submissions.form.image_set.add_more_help", {
          max: this.imageSet.max,
        })
      : i18n("npn_submissions.form.upload.images_add_more_help");
  }

  // Per-image notes and the "Main" badge only make sense once there's more than
  // one image; with a single image they're noise.
  get hasMultipleImages() {
    return this.images.length > 1;
  }

  // The combined, insert-ready photo-metadata offer, or null when no image
  // yielded readable EXIF. Blocks follow the current image order (so reordering
  // reorders the offer). With a single image the block is unlabeled, matching
  // the original behaviour; with several, each block is labeled by that image's
  // note (if the photographer wrote one) or a "Image N" fallback, so reviewers
  // can tell which settings belong to which photo.
  get photoMetadata() {
    const byId = this.photoMetadataById;
    const blocks = this.images
      .map((entry, index) => ({ entry, index, meta: byId[entry.upload.id] }))
      .filter((item) => item.meta);
    if (blocks.length === 0) {
      return null;
    }
    if (this.images.length === 1) {
      return blocks[0].meta;
    }
    return blocks
      .map(({ entry, index, meta }) => {
        const label =
          (entry.note || "").trim() ||
          i18n("npn_submissions.form.photo_metadata.image_label", {
            number: index + 1,
          });
        return `**${label}**\n${meta}`;
      })
      .join("\n\n");
  }

  // `adaptive: true` marks a feedback-request field that should show the
  // focus-tailored examples and prompt chips.
  // `compact: true` shrinks the default textarea height so an optional
  // field reads as quieter context alongside a required primary field.
  def(
    key,
    {
      labelKey,
      helpKey = null,
      required = false,
      adaptive = false,
      optional = false,
      compact = false,
    }
  ) {
    const missing =
      required &&
      this.attemptedSubmit &&
      (this.fields[key] || "").trim().length === 0;
    return {
      key,
      fieldId: `npn-field-${key}`,
      label: i18n(`npn_submissions.form.fields.${labelKey}.label`),
      help: helpKey
        ? i18n(`npn_submissions.form.fields.${helpKey}.help`)
        : null,
      required,
      // Subtle "(optional)" hint for fields we deliberately mark as optional.
      optional,
      compact,
      examples: adaptive ? this.feedbackExampleProps : null,
      chips: adaptive ? this.focusChips : null,
      // Mirror the project form's field(): surface an inline required error after
      // a submit attempt. The backend enforces these per-style required fields.
      error: missing ? i18n("npn_submissions.form.field_required") : null,
    };
  }

  get technicalField() {
    const focus = this.selectedFocus;
    // Until a feedback focus is chosen, the required/optional state is not yet
    // finalized — render neutral "pending" help and no required marker.
    let variant = "help_pending";
    if (focus === "technical") {
      variant = "help_technical";
    } else if (focus === "both") {
      variant = "help_both";
    } else if (focus === "artistic") {
      variant = "help_artistic";
    }
    return {
      key: "technical_details",
      fieldId: "npn-field-technical_details",
      label: i18n("npn_submissions.form.fields.technical_details.label"),
      help: i18n(`npn_submissions.form.fields.technical_details.${variant}`),
      required: this.technicalRequired,
      // Mark "(optional)" only once a non-technical focus is chosen; while the
      // focus is still pending the field shows neutral "pending" help instead.
      optional: !!focus && !this.technicalRequired,
      examples: null,
      chips: null,
      withMetadata: true,
      error: this.technicalMissing
        ? i18n("npn_submissions.form.fields.technical_details.required_error")
        : null,
    };
  }

  // Standard and In-Depth render their fields followed by Technical Details.
  get standardFields() {
    let fields;
    if (this.selectedStyle === "standard") {
      fields = [
        this.def("about_this_image", {
          labelKey: "about_this_image",
          helpKey: "about_this_image",
          optional: true,
        }),
        this.def("feedback_requested", {
          labelKey: "feedback_requested_standard",
          helpKey: "feedback_requested_standard",
          required: true,
          adaptive: true,
        }),
      ];
    } else if (this.selectedStyle === "in_depth") {
      // Simplified In-Depth flow: basic context → why this image → what
      // you're trying to express → where feedback would help most. Only the
      // final ask is required; everything before it is optional invitation
      // for reflection. The previous "Self-Critique" worksheet step is
      // dropped entirely (the new "express or explore" field absorbs the
      // creative-direction role naturally).
      //
      // Field-key choices preserve beta-era draft data without migration:
      //   - `creative_intent` (data key) now carries "Why This Image?"
      //   - `creative_direction` (data key) now carries "What are you
      //     trying to express or explore?"
      //   - `feedback_requested` (data key, shared with Standard) now
      //     carries "Where would feedback be most helpful?"
      // Optional invitation fields render with a shorter default textarea
      // (`compact: true`) so the required "Where would feedback be most
      // helpful?" anchor remains the primary visual weight of the section.
      // Users can still type freely — the textareas grow on input.
      fields = [
        this.def("about_this_image", {
          labelKey: "about_this_image",
          helpKey: "about_this_image",
          optional: true,
          compact: true,
        }),
        this.def("creative_intent", {
          labelKey: "creative_intent",
          helpKey: "creative_intent",
          optional: true,
          compact: true,
        }),
        this.def("creative_direction", {
          labelKey: "creative_direction",
          helpKey: "creative_direction",
          optional: true,
          compact: true,
        }),
        this.def("feedback_requested", {
          labelKey: "feedback_requested_in_depth",
          helpKey: "feedback_requested_in_depth",
          required: true,
          adaptive: true,
        }),
      ];
    } else {
      return [];
    }
    return [...fields, this.technicalField];
  }

  get reactionQuestionsField() {
    return this.def("questions_for_viewers", {
      labelKey: "questions_for_viewers",
      helpKey: "questions_for_viewers",
      required: true,
      adaptive: true,
    });
  }

  get reactionHiddenFields() {
    return [
      this.def("about_this_image", {
        labelKey: "about_this_image",
        helpKey: "about_this_image",
        optional: true,
      }),
      this.technicalField,
      this.def("feedback_after", { labelKey: "feedback_after" }),
    ];
  }

  // A save on its way isn't among these. The buttons then wait for it, because
  // one that is turned off loses the keyboard's place.
  get busy() {
    return this.uploading || this.submitting || this.previewing;
  }

  // Save Draft and Preview stay enabled when the daily limit is reached; only
  // the final submit is blocked.
  get submitDisabled() {
    return this.busy || (!this.editing && this.limitReached);
  }

  // Critique style drives which question fields appear. Prompt to choose it
  // once the user has engaged elsewhere (picked a focus) or tried to submit.
  get showStylePrompt() {
    return (
      !this.selectedStyle && (!!this.selectedFocus || this.attemptedSubmit)
    );
  }

  // Feedback focus drives whether Technical Details is required. Prompt to
  // choose it once a style is picked or the user tries to submit.
  get showFocusPrompt() {
    return (
      !this.selectedFocus && (!!this.selectedStyle || this.attemptedSubmit)
    );
  }

  get technicalRequired() {
    return this.selectedFocus === "technical";
  }

  // Technical details are satisfied by either typed text or a metadata
  // screenshot. Mirrors the backend's "text OR screenshot" rule.
  get hasTechnicalContent() {
    return (
      !!(this.fields.technical_details || "").trim() ||
      !!this.metadataScreenshot
    );
  }

  get technicalMissing() {
    return (
      this.attemptedSubmit &&
      this.technicalRequired &&
      !this.hasTechnicalContent
    );
  }

  get imagesMissing() {
    return this.attemptedSubmit && this.tooFewImages;
  }

  get titleMissing() {
    return this.attemptedSubmit && this.title.trim().length === 0;
  }

  // A set of favorites (the Year-End Showcase) spans genres and is never an
  // Editors' Pick candidate, so it takes no descriptive tags. The backend
  // drops any that arrive anyway.
  get tagsRequired() {
    return !this.imageSet;
  }

  get tagsMissing() {
    return this.attemptedSubmit && this.tagsRequired && this.tags.length === 0;
  }

  // Mirrors the backend's required-field rules so we can guide inline instead of
  // waiting for a submit-time server error. The backend remains the source of
  // truth and re-checks everything (plus per-style required fields).
  // Per-style question fields (excluding Technical Details, which has its own
  // required/optional logic). Lets the client mirror the backend's per-style
  // required-field rules instead of only catching them at submit time.
  get questionFields() {
    const fields =
      this.selectedStyle === "reaction"
        ? [this.reactionQuestionsField, ...this.reactionHiddenFields]
        : this.standardFields;
    return fields.filter((field) => field.key !== "technical_details");
  }

  get canSubmitClientSide() {
    if (this.tooFewImages) {
      return false;
    }
    if (this.title.trim().length === 0) {
      return false;
    }
    if (this.tagsRequired && this.tags.length === 0) {
      return false;
    }
    if (!this.selectedStyle || !this.selectedFocus) {
      return false;
    }
    if (
      this.questionFields.some(
        (field) =>
          field.required && (this.fields[field.key] || "").trim().length === 0
      )
    ) {
      return false;
    }
    if (this.technicalRequired && !this.hasTechnicalContent) {
      return false;
    }
    return !this.rawFileIsFinished;
  }

  // Human-readable list of required fields still missing, mirroring
  // canSubmitClientSide. Surfaced near the submit button so the user isn't left
  // hunting for a highlighted field that may be scrolled off-screen.
  get missingRequirements() {
    const missing = [];
    if (this.tooFewImages) {
      missing.push({
        label: i18n("npn_submissions.form.images.label"),
        selector: "#npn-images-field",
      });
    }
    if (this.title.trim().length === 0) {
      missing.push({
        label: i18n("npn_submissions.form.title_label"),
        selector: "#npn-title",
      });
    }
    if (this.tagsRequired && this.tags.length === 0) {
      missing.push({
        label: i18n("npn_submissions.form.tags_label"),
        selector: "#npn-tags-field",
      });
    }
    if (!this.selectedStyle) {
      missing.push({
        label: i18n("npn_submissions.form.style_label"),
        selector: "#npn-style-cards",
      });
    }
    if (!this.selectedFocus) {
      missing.push({
        label: i18n("npn_submissions.form.focus_label"),
        selector: "#npn-focus-cards",
      });
    }
    this.questionFields.forEach((field) => {
      if (
        field.required &&
        (this.fields[field.key] || "").trim().length === 0
      ) {
        missing.push({ label: field.label, selector: `#${field.fieldId}` });
      }
    });
    if (this.technicalRequired && !this.hasTechnicalContent) {
      missing.push({
        label: i18n("npn_submissions.form.fields.technical_details.label"),
        selector: "#npn-field-technical_details",
      });
    }
    if (this.rawFileIsFinished) {
      missing.push({
        label: i18n("npn_submissions.raw_file.label"),
        selector: "#npn-raw-file-field",
      });
    }
    return missing;
  }

  get showValidationSummary() {
    return this.attemptedSubmit && this.missingRequirements.length > 0;
  }

  @action
  updateTitle(event) {
    this.title = event.target.value;
    this.scheduleAutosave();
  }

  @action
  selectStyle(style) {
    this.selectedStyle = style;
    this.scheduleAutosave();
  }

  @action
  selectFocus(focus) {
    this.selectedFocus = focus;
    this.scheduleAutosave();
  }

  @action
  updateProcessingExamples(event) {
    this.processingExamplesAllowed = event.target.checked;
    this.scheduleAutosave();
  }

  // --- AI tag suggestions ------------------------------------------------------

  get tagSuggestionsEnabled() {
    return !!this.siteSettings.npn_submissions_ai_tag_suggestions_enabled;
  }

  get pendingTagSuggestions() {
    return pendingSuggestions(this.suggestedTags, this.tags);
  }

  // Ask the server which existing tags fit the main photograph. Runs when the
  // main image changes; never blocks or errors the form, since it's only a
  // helper.
  async suggestTagsForMainImage() {
    if (!this.tagSuggestionsEnabled) {
      return;
    }
    const uploadId = mainUploadId(this.images);
    if (uploadId === this.tagSuggestionsUploadId) {
      return;
    }
    this.tagSuggestionsUploadId = uploadId;
    this.suggestedTags = [];
    if (!uploadId) {
      this.suggestingTags = false;
      return;
    }

    this.suggestingTags = true;
    let tags = [];
    try {
      const result = await ajax("/npn-submissions/suggest-tags", {
        type: "POST",
        data: { upload_id: uploadId },
      });
      tags = result?.tags || [];
    } catch {
      tags = [];
    }
    if (this.isDestroying || this.isDestroyed) {
      return;
    }
    if (this.tagSuggestionsUploadId === uploadId) {
      this.suggestedTags = tags;
      this.suggestingTags = false;
    }
  }

  @action
  addSuggestedTag(name) {
    if (!this.tags.includes(name)) {
      this.updateTags([...this.tags, name]);
    }
  }

  @action
  addAllSuggestedTags() {
    this.updateTags([...this.tags, ...this.pendingTagSuggestions]);
  }

  @action
  updateTags(tags) {
    this.tags = (tags || []).map((tag) =>
      typeof tag === "string" ? tag : (tag.name ?? tag.id)
    );
    this.scheduleAutosave();
  }

  @action
  updateField(key, event) {
    this.fields = { ...this.fields, [key]: event.target.value };
    this.scheduleAutosave();
  }

  // Called only when the user explicitly opts into "Add this to my request"
  // from inside an open chip panel — never on a bare chip click. Existing text
  // is preserved; the prompt is appended after a blank line so it reads as a
  // new paragraph, matching how Technical Details quick templates behave.
  @action
  appendChip(fieldId, key, text) {
    const current = this.fields[key] || "";
    const next =
      current.trim().length === 0
        ? text
        : `${current.replace(/\s+$/, "")}\n\n${text}`;
    // Controlled DEditor: setting the tracked value pushes it into the editor
    // via `@value`; then move focus to the editing surface.
    this.fields = { ...this.fields, [key]: next };
    focusFieldBySelector(`#${fieldId}`);
    this.scheduleAutosave();
  }

  // Insert an optional Technical Details template. Never overwrites: an empty
  // field gets the template as-is; otherwise it's appended after a blank line.
  @action
  appendTemplate(fieldId, key, text) {
    const current = this.fields[key] || "";
    const next =
      current.trim().length === 0
        ? text
        : `${current.replace(/\s+$/, "")}\n\n${text}`;
    this.fields = { ...this.fields, [key]: next };
    focusFieldBySelector(`#${fieldId}`);
    this.scheduleAutosave();
  }

  // Images are edited (upload/reorder/notes) by NpnImageList, which hands back
  // the new ordered array here.
  @action
  setImages(next) {
    this.images = next;
    this.suggestTagsForMainImage();
    // If all photos are removed, drop any metadata read from them. Per-image
    // entries for individually removed images are harmless (the `photoMetadata`
    // getter only reads ids still present), so we only reset when the list empties.
    if (next.length === 0) {
      this.photoMetadataById = {};
      this.photoMetadataChecked = false;
      this.photoMetadataUsed = false;
    }
    this.scheduleAutosave();
  }

  // Called for each image as it's added. Read safe EXIF from the original file
  // in the browser and stash the formatted text keyed by upload id so we can
  // offer an opt-in "Use photo metadata" button covering every image.
  // Fire-and-forget and fully defensive: it never throws and never blocks
  // upload/draft/preview/submit.
  @action
  async captureImageMetadata(upload, file) {
    const stillShown = this.autosaver.watch();
    const metadata = await extractPhotoMetadata(file);
    if (!stillShown()) {
      return;
    }
    this.photoMetadataChecked = true;
    if (metadata) {
      this.photoMetadataById = {
        ...this.photoMetadataById,
        [upload.id]: metadata,
      };
      // A newly captured image extends the offer, so re-prompt to insert the
      // now-larger set rather than leaving the helper in its "added" state.
      this.photoMetadataUsed = false;
    }
  }

  // Insert the extracted photo metadata into Technical Details (append after a
  // blank line / never overwrite, via appendTemplate), and flip the helper to
  // its "added" state so the box stays put instead of disappearing.
  @action
  usePhotoMetadata(fieldId, key, text) {
    this.appendTemplate(fieldId, key, text);
    this.photoMetadataUsed = true;
  }

  @action
  addMetadataFile(files) {
    return this.uploads.add("metadataScreenshot", files);
  }

  @action
  removeMetadataScreenshot() {
    this.metadataScreenshot = null;
    this.scheduleAutosave();
  }

  @action
  addRawFile(files) {
    return this.uploads.add("rawFile", files);
  }

  @action
  removeRawFile() {
    this.rawFile = null;
    this.rawFileCompare = null;
    this.scheduleAutosave();
  }

  @action
  updateRawFileNote(note) {
    this.rawFileNote = note;
    this.scheduleAutosave();
  }

  @action
  setRawFileCompare(mode) {
    this.rawFileCompare = mode;
    this.scheduleAutosave();
  }

  buildPayload() {
    return {
      submission_type: this.submissionType,
      critique_style: this.selectedStyle,
      title: this.title,
      client_timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      data: {
        feedback_focus: this.selectedFocus,
        images: this.images.map((entry) => ({
          upload_id: entry.upload.id,
          note: entry.note || "",
        })),
        metadata_screenshot_upload_id: this.metadataScreenshot?.id ?? null,
        raw_file_upload_id: (this.offersRawFile && this.rawFile?.id) || null,
        raw_file_note: this.rawFileNote,
        raw_file_compare: this.rawFileCompare,
        tags: this.tags,
        processing_examples_allowed: this.processingExamplesAllowed,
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

  // Offer "Start New" once there's an active draft or meaningful content to
  // clear; a pristine blank form has nothing to reset.
  get showStartNew() {
    return !this.editing && (!!this.draftId || this.hasMeaningfulContent);
  }

  // Label adapts to the current submission type (image vs weekly challenge).
  get startNewLabel() {
    return i18n(`npn_submissions.form.drafts.start_new.${this.submissionType}`);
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

  // Reset to a blank submission of the SAME type. The current draft is left
  // saved on the server (we only detach from it) and becomes resumable again;
  // autosave stays idle until the new submission has meaningful content. The
  // question textareas are removed from the DOM when the style clears, so no
  // manual textarea clearing is needed here.
  resetForm() {
    this.autosaver.reset();
    this.draftId = null;
    this.title = "";
    this.images = [];
    this.metadataScreenshot = null;
    this.rawFile = null;
    this.rawFileNote = "";
    this.rawFileCompare = null;
    this.photoMetadataById = {};
    this.photoMetadataChecked = false;
    this.photoMetadataUsed = false;
    this.tags = [];
    this.suggestedTags = [];
    this.suggestingTags = false;
    this.tagSuggestionsUploadId = null;
    this.selectedStyle = null;
    this.selectedFocus = null;
    this.processingExamplesAllowed = true;
    this.fields = {};
    this.attemptedSubmit = false;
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
    if (again && !this.justListed) {
      goToField(this.missingRequirements[0].selector);
      return;
    }
    let selector;
    if (this.images.length === 0) {
      selector = ".npn-upload-zone input";
    } else if (this.title.trim().length === 0) {
      selector = "#npn-title";
    } else if (this.tags.length === 0) {
      selector = "#npn-tags-field .select-kit-header";
    } else if (!this.selectedStyle) {
      selector = "#npn-style-cards .npn-card";
    } else if (!this.selectedFocus) {
      selector = "#npn-focus-cards .npn-card";
    } else if (this.technicalMissing) {
      selector = "#npn-field-technical_details";
    }
    if (selector) {
      // Move focus for accessibility, but don't scroll the viewport away from
      // the buttons — the validation summary by the submit button already says
      // what's missing.
      focusFieldBySelector(selector);
    }
  }

  @action
  async openPreview() {
    if (this.previewing) {
      return;
    }
    const again = this.showValidationSummary;
    this.attemptedSubmit = true;

    // The backend re-validates, but gate here so an incomplete form gets the
    // same inline guidance as Submit rather than a preview error dialog.
    if (!this.canSubmitClientSide) {
      this.focusFirstMissing(again);
      return;
    }

    this.previewing = true;
    const stillShown = this.autosaver.watch();
    try {
      await this.autosaver.savesDone();
      if (!stillShown()) {
        return;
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
          // The title becomes the topic title, shown above the post on the topic
          // page; surface it here so the preview matches.
          title: this.title,
          cooked: result.cooked,
          markdown: result.markdown,
          // Tags that will be applied (includes the auto weekly tag), shown as
          // preview metadata outside the post body.
          tags: result.tags,
          // It isn't in the post's text, so the preview has to say it's there.
          hasRawFile: this.offersRawFile && !!this.rawFile,
          // Mirror the form's daily-limit state so the modal's submit matches.
          // Editing a published post never counts against the limit.
          submitDisabled: !this.editing && this.limitReached,
          submitDisabledReason:
            !this.editing && this.limitReached
              ? i18n("npn_submissions.form.daily_limit.short")
              : null,
          submitLabel: this.editing ? "npn_submissions.form.edit.save" : null,
          // Submit from the modal runs the normal submit path; the modal closes
          // on the resulting route transition.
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
    // Hard stop in case the disabled button is bypassed; the backend enforces
    // this too, but this avoids a pointless round-trip and error dialog.
    if (this.limitReached) {
      return false;
    }
    const again = this.showValidationSummary;
    this.attemptedSubmit = true;

    // Surface the inline prompts (now visible) and stop before the round-trip.
    // The backend still validates everything on the real submit below.
    if (!this.canSubmitClientSide) {
      this.focusFirstMissing(again);
      return;
    }

    return submitForm(this);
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
    <form class="npn-image-form" {{on "submit" this.submit}}>
      <header class="npn-image-form__intro">
        <h2>{{this.introTitle}}</h2>
        <p class="npn-image-form__lead">
          {{this.introLead}}
        </p>

        {{#if this.editedOutsideForm}}
          <div class="npn-image-form__notice" role="alert">
            {{i18n "npn_submissions.form.edit.edited_outside_form"}}
          </div>
        {{/if}}

        {{#unless this.editing}}
          <NpnExpandableExample
            @summary={{i18n "npn_submissions.form.intro.help_summary"}}
          >
            <p>{{i18n "npn_submissions.form.intro.exchange"}}</p>
            <p>{{i18n "npn_submissions.form.intro.daily_limit"}}</p>
            <p class="npn-image-form__help-links">
              <span>{{i18n "npn_submissions.form.intro.help_prefix"}}</span>
              <a
                href="/submit?type=help"
                target="_blank"
                rel="noopener noreferrer"
              >
                {{i18n "npn_submissions.form.intro.help_link"}}
              </a>
              {{#if this.critiqueGuideUrl}}
                <a
                  href={{this.critiqueGuideUrl}}
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  {{i18n "npn_submissions.form.intro.help_guide"}}
                </a>
              {{/if}}
            </p>
          </NpnExpandableExample>
        {{/unless}}
      </header>

      {{#if this.otherFormUrl}}
        <p class="npn-form-invite">
          <span>{{i18n "npn_submissions.photo_form.invite.text"}}</span>
          <a href={{this.otherFormUrl}} {{on "click" this.switchForm}}>
            {{i18n "npn_submissions.photo_form.invite.link"}}
          </a>
        </p>
      {{/if}}

      {{#if this.showWeeklyPanel}}
        <NpnWeeklyChallengePanel />
      {{/if}}

      {{#if this.limitReached}}
        <div class="npn-image-form__notice" aria-live="polite">
          {{i18n "npn_submissions.form.daily_limit.notice"}}
        </div>
      {{/if}}

      <NpnLightroomNotice @state={{this.lightroomState}} />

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
        {{i18n "npn_submissions.form.sections.image"}}
      </h3>

      <div
        id="npn-images-field"
        class="npn-image-form__field
          {{if this.imagesMissing 'npn-image-form__field--needs-attention'}}"
      >
        <label>
          {{i18n "npn_submissions.form.images.label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        {{#if this.imagesLocked}}
          <NpnLockedImages @images={{this.lockedImages}} />
        {{else}}
          <p class="npn-help">{{this.imagesHelp}}</p>

          <NpnImageList
            @images={{this.images}}
            @onChange={{this.setImages}}
            @uploads={{this.uploads}}
            @place="images"
            @wholeForm={{true}}
            @maxImages={{this.maxImages}}
            @uploadLabel={{i18n "npn_submissions.form.upload.images"}}
            @addMoreLabel={{this.imagesAddMoreLabel}}
            @addMoreHelp={{this.imagesAddMoreHelp}}
            @enableNotes={{this.hasMultipleImages}}
            @notePlaceholder={{i18n
              "npn_submissions.form.images.note_placeholder"
            }}
            @badge={{this.imagesBadge}}
            @mainBadgeText={{i18n "npn_submissions.form.images.main_badge"}}
            @numberLabel={{i18n "npn_submissions.form.image_set.number_label"}}
            @singleLarge={{true}}
            @showLargeImageWarning={{true}}
          />
        {{/if}}

        {{#if this.imagesMissing}}
          <p class="npn-image-form__prompt" aria-live="polite">
            {{this.imagesPrompt}}
          </p>
        {{/if}}

        <NpnExpandableExample
          @summary={{i18n "npn_submissions.form.specs.summary"}}
        >
          <ul class="npn-image-form__specs">
            <li>{{i18n "npn_submissions.form.specs.format"}}</li>
            <li>{{i18n "npn_submissions.form.specs.color_profile"}}</li>
            <li>{{i18n "npn_submissions.form.specs.dimensions"}}</li>
            <li>
              {{i18n
                "npn_submissions.form.specs.file_size"
                threshold=this.downsampleThreshold
              }}
            </li>
            <li>{{i18n "npn_submissions.form.specs.quality"}}</li>
            <li>{{i18n "npn_submissions.form.specs.best_practice"}}</li>
            {{#if this.exportGuideUrl}}
              <li>
                {{i18n "npn_submissions.form.specs.learn_more_prefix"}}
                <a
                  href={{this.exportGuideUrl}}
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  {{i18n "npn_submissions.form.specs.learn_more_link"}}
                </a>
              </li>
            {{/if}}
          </ul>
        </NpnExpandableExample>
      </div>

      <div
        class="npn-image-form__field
          {{if this.titleMissing 'npn-image-form__field--needs-attention'}}"
      >
        <label for="npn-title">
          {{i18n "npn_submissions.form.title_label"}}
          <span class="npn-required">{{i18n
              "npn_submissions.form.required"
            }}</span>
        </label>
        <input
          id="npn-title"
          type="text"
          value={{this.title}}
          {{on "input" this.updateTitle}}
        />
        {{#if this.titleMissing}}
          <p class="npn-image-form__prompt" aria-live="polite">
            {{i18n "npn_submissions.form.prompts.enter_title"}}
          </p>
        {{/if}}
      </div>

      {{#if this.tagsRequired}}
        <div
          id="npn-tags-field"
          class="npn-image-form__field
            {{if this.tagsMissing 'npn-image-form__field--needs-attention'}}"
        >
          <label>
            {{i18n "npn_submissions.form.tags_label"}}
            <span class="npn-required">{{i18n
                "npn_submissions.form.required"
              }}</span>
          </label>
          {{! Tag-aware chooser subclasses route both dropdown rows and the
          selected-pill chips through `dDiscourseTag`, so the Tag Icons theme
          component's `replaceTagRenderer` override carries icons into the
          chooser without this plugin reading any theme settings. See
          npn-tag-multi-select.js / npn-tag-chooser.js. }}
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
          <NpnTagSuggestions
            @suggestions={{this.pendingTagSuggestions}}
            @loading={{this.suggestingTags}}
            @onAdd={{this.addSuggestedTag}}
            @onAddAll={{this.addAllSuggestedTags}}
          />
          {{#if this.tagsMissing}}
            <p class="npn-image-form__prompt" aria-live="polite">
              {{i18n "npn_submissions.form.prompts.add_tags"}}
            </p>
          {{/if}}
        </div>
      {{/if}}

      {{#if this.offersRawFile}}
        <NpnRawFileField
          @upload={{this.rawFile}}
          @finished={{this.finishedUpload}}
          @note={{this.rawFileNote}}
          @compare={{this.rawFileCompare}}
          @busy={{this.uploadingRawFile}}
          @folded={{true}}
          @hidden={{eq this.selectedStyle "reaction"}}
          @onFiles={{this.addRawFile}}
          @onRemove={{this.removeRawFile}}
          @onNote={{this.updateRawFileNote}}
          @onCompare={{this.setRawFileCompare}}
        />
      {{/if}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.critique_direction"}}
      </h3>

      <div
        class="npn-image-form__field
          {{if this.showStylePrompt 'npn-image-form__field--needs-attention'}}"
      >
        <label id="npn-style-label">{{i18n
            "npn_submissions.form.style_label"
          }}</label>
        <div
          id="npn-style-cards"
          class="npn-image-form__cards"
          role="group"
          aria-labelledby="npn-style-label"
        >
          {{#each this.styleCards as |card|}}
            <button
              type="button"
              class="npn-card
                {{if (eq this.selectedStyle card.id) 'is-selected'}}"
              aria-pressed={{if (eq this.selectedStyle card.id) "true" "false"}}
              {{on "click" (fn this.selectStyle card.id)}}
            >
              <span class="npn-card__title">{{card.title}}</span>
              <span class="npn-card__desc">{{card.description}}</span>
            </button>
          {{/each}}
        </div>
        {{#if this.showStylePrompt}}
          <p class="npn-image-form__prompt" aria-live="polite">
            {{i18n "npn_submissions.form.prompts.choose_style"}}
          </p>
        {{/if}}
      </div>

      <div
        class="npn-image-form__field
          {{if this.showFocusPrompt 'npn-image-form__field--needs-attention'}}"
      >
        <label id="npn-focus-label">{{i18n
            "npn_submissions.form.focus_label"
          }}</label>
        <div
          id="npn-focus-cards"
          class="npn-image-form__cards"
          role="group"
          aria-labelledby="npn-focus-label"
        >
          {{#each this.focusCards as |card|}}
            <button
              type="button"
              class="npn-card
                {{if (eq this.selectedFocus card.id) 'is-selected'}}"
              aria-pressed={{if (eq this.selectedFocus card.id) "true" "false"}}
              {{on "click" (fn this.selectFocus card.id)}}
            >
              <span class="npn-card__title">{{card.title}}</span>
              <span class="npn-card__desc">{{card.description}}</span>
            </button>
          {{/each}}
        </div>
        {{#if this.showFocusPrompt}}
          <p class="npn-image-form__prompt" aria-live="polite">
            {{i18n "npn_submissions.form.prompts.choose_focus"}}
          </p>
        {{/if}}
      </div>

      <div class="npn-image-form__field npn-image-form__processing-examples">
        <label class="npn-image-form__checkbox" for="npn-processing-examples">
          <input
            id="npn-processing-examples"
            type="checkbox"
            checked={{this.processingExamplesAllowed}}
            {{on "change" this.updateProcessingExamples}}
          />
          <span>{{i18n "npn_submissions.form.processing_examples.label"}}</span>
        </label>
        <p class="npn-help">
          {{i18n "npn_submissions.form.processing_examples.help"}}
        </p>
      </div>

      {{#if this.selectedStyle}}
        <h3 class="npn-form-section">
          {{i18n "npn_submissions.form.sections.questions"}}
        </h3>

        {{! Single hint at the top of the freeform-fields section so the
        Markdown/@mention reminder isn't repeated under every textarea. }}
        <p class="npn-field__hint">
          {{i18n "npn_submissions.form.markdown_supported"}}
        </p>

        {{#if (eq this.selectedStyle "reaction")}}
          {{#let this.reactionQuestionsField as |field|}}
            <NpnField
              @fieldId={{field.fieldId}}
              @label={{field.label}}
              @help={{field.help}}
              @required={{field.required}}
              @optional={{field.optional}}
              @compact={{field.compact}}
              @examples={{field.examples}}
              @chips={{field.chips}}
              @error={{field.error}}
              @withMetadata={{field.withMetadata}}
              @metadataUpload={{this.metadataScreenshot}}
              @metadataUploading={{this.uploading}}
              @onMetadataFiles={{this.addMetadataFile}}
              @onRemoveMetadata={{this.removeMetadataScreenshot}}
              @photoMetadataChecked={{this.photoMetadataChecked}}
              @value={{get this.fields field.key}}
              @categoryId={{this.categoryId}}
              @onChange={{fn this.updateField field.key}}
              @onChip={{fn this.appendChip field.fieldId field.key}}
              @onTemplate={{fn this.appendTemplate field.fieldId field.key}}
              @photoMetadata={{this.photoMetadata}}
              @photoMetadataUsed={{this.photoMetadataUsed}}
              @onUsePhotoMetadata={{fn
                this.usePhotoMetadata
                field.fieldId
                field.key
              }}
            />
          {{/let}}

          <h3>{{i18n "npn_submissions.form.hidden_notes.label"}}</h3>
          <p class="npn-help">{{i18n
              "npn_submissions.form.hidden_notes.help"
            }}</p>

          {{#each this.reactionHiddenFields key="key" as |field|}}
            <NpnField
              @fieldId={{field.fieldId}}
              @label={{field.label}}
              @help={{field.help}}
              @required={{field.required}}
              @optional={{field.optional}}
              @compact={{field.compact}}
              @examples={{field.examples}}
              @chips={{field.chips}}
              @error={{field.error}}
              @withMetadata={{field.withMetadata}}
              @metadataUpload={{this.metadataScreenshot}}
              @metadataUploading={{this.uploading}}
              @onMetadataFiles={{this.addMetadataFile}}
              @onRemoveMetadata={{this.removeMetadataScreenshot}}
              @photoMetadataChecked={{this.photoMetadataChecked}}
              @value={{get this.fields field.key}}
              @categoryId={{this.categoryId}}
              @onChange={{fn this.updateField field.key}}
              @onChip={{fn this.appendChip field.fieldId field.key}}
              @onTemplate={{fn this.appendTemplate field.fieldId field.key}}
              @photoMetadata={{this.photoMetadata}}
              @photoMetadataUsed={{this.photoMetadataUsed}}
              @onUsePhotoMetadata={{fn
                this.usePhotoMetadata
                field.fieldId
                field.key
              }}
            />
          {{/each}}
        {{else}}
          {{#each this.standardFields key="key" as |field|}}
            <NpnField
              @fieldId={{field.fieldId}}
              @label={{field.label}}
              @help={{field.help}}
              @required={{field.required}}
              @optional={{field.optional}}
              @compact={{field.compact}}
              @examples={{field.examples}}
              @chips={{field.chips}}
              @error={{field.error}}
              @withMetadata={{field.withMetadata}}
              @metadataUpload={{this.metadataScreenshot}}
              @metadataUploading={{this.uploading}}
              @onMetadataFiles={{this.addMetadataFile}}
              @onRemoveMetadata={{this.removeMetadataScreenshot}}
              @photoMetadataChecked={{this.photoMetadataChecked}}
              @value={{get this.fields field.key}}
              @categoryId={{this.categoryId}}
              @onChange={{fn this.updateField field.key}}
              @onChip={{fn this.appendChip field.fieldId field.key}}
              @onTemplate={{fn this.appendTemplate field.fieldId field.key}}
              @photoMetadata={{this.photoMetadata}}
              @photoMetadataUsed={{this.photoMetadataUsed}}
              @onUsePhotoMetadata={{fn
                this.usePhotoMetadata
                field.fieldId
                field.key
              }}
            />
          {{/each}}
        {{/if}}
      {{/if}}

      <h3 class="npn-form-section">
        {{i18n "npn_submissions.form.sections.review"}}
      </h3>

      {{#if this.selectedStyle}}
        <div class="npn-image-form__review">
          <strong>{{i18n "npn_submissions.form.review.heading"}}</strong>
          <ul>
            <li>{{i18n "npn_submissions.form.review.item_feedback"}}</li>
            <li>{{i18n "npn_submissions.form.review.item_technical"}}</li>
            <li>{{i18n "npn_submissions.form.review.item_images"}}</li>
          </ul>
        </div>
      {{/if}}

      <p class="npn-image-form__participation">
        {{i18n "npn_submissions.form.participation_reminder"}}
      </p>

      {{#if this.showValidationSummary}}
        <div class="npn-image-form__validation" aria-live="assertive">
          <p>{{i18n "npn_submissions.form.validation.heading"}}</p>
          <ul>
            {{#each this.missingRequirements key="label" as |field|}}
              <li>
                <button
                  type="button"
                  class="npn-image-form__validation-link"
                  {{on "click" (fn this.goToMissing field.selector)}}
                >{{field.label}}</button>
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
            "npn_submissions.form.submit"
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
