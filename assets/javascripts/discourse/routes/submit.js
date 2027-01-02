import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";
import {
  chooseEditForm,
  chooseImageForm,
  rememberedImageForm,
} from "../lib/npn-form-choice";

const VALID_TYPES = [
  "image",
  "project",
  "weekly_challenge",
  "introduction",
  "new_member_image",
  "help",
];

// What the page is called: the heading of the form on it.
const TITLES = {
  image: "form.intro.image.title",
  weekly_challenge: "form.intro.weekly_challenge.title",
  project: "form.project.intro.title",
  introduction: "introduction.intro.title",
  new_member_image: "new_member_image.intro.title",
  help: "help.intro.title",
};

export default class SubmitRoute extends DiscourseRoute {
  @service currentUser;
  @service siteSettings;

  queryParams = {
    type: { refreshModel: true },
    edit: { refreshModel: true },
    form: { refreshModel: true },
    draft: { refreshModel: true },
    lightroom: { refreshModel: true },
  };

  titleToken() {
    const { canSubmit, editState, resolvedType } = this.currentModel ?? {};
    if (canSubmit && resolvedType) {
      const title = editState ? "form.edit.title" : TITLES[resolvedType];
      return i18n(`npn_submissions.${title}`);
    }
  }

  async model(params, transition) {
    const base = {
      cameFromForum: !!transition.from,
      signedIn: !!this.currentUser,
      canSubmit: !!this.currentUser?.can_npn_submit,
      // Signed in, but not in an allowed group: point them to the Member Hub
      // (when an address is set) instead of a bare "no permission" line.
      needsMembership:
        !!this.currentUser?.npn_submit_needs_membership &&
        !!this.siteSettings.npn_submissions_member_hub_url,
    };

    // /submit?edit=<submission id>: reopen a published post in its form. The
    // submission's own type picks the form; `type` is ignored.
    if (params.edit) {
      if (!this.currentUser) {
        return { ...base, resolvedType: null, invalid: false };
      }
      try {
        const editState = await ajax(
          `/npn-submissions/submissions/${encodeURIComponent(params.edit)}/edit`,
          // See isConnectionError() in npn-upload-size.js.
          { ignoreUnsent: false }
        );
        const type = editState.submission?.submission_type;
        return {
          ...base,
          // Editing your own post doesn't need the submit permission; the
          // server already checked ownership and Discourse's edit rules.
          canSubmit: true,
          requestedType: type,
          resolvedType: VALID_TYPES.includes(type) ? type : null,
          invalid: !VALID_TYPES.includes(type),
          editState,
          useNewForm:
            chooseEditForm({
              enabled:
                !!this.siteSettings.npn_submissions_new_image_form_enabled,
              formVersion: editState.submission?.data?.form_version,
            }) === "new",
        };
      } catch (e) {
        return {
          ...base,
          canSubmit: true,
          resolvedType: null,
          invalid: false,
          editError: extractError(e),
        };
      }
    }

    const requested = params.type;
    const valid = VALID_TYPES.includes(requested);
    return {
      ...base,
      requestedType: requested ?? null,
      resolvedType: valid ? requested : null,
      invalid: requested != null && !valid,
      // Which image form opens: ?form=new / ?form=classic, else the form this
      // member last switched to, else the site default. ?draft=<id> reopens a
      // draft (used when switching between the forms).
      useNewForm:
        chooseImageForm({
          enabled: !!this.siteSettings.npn_submissions_new_image_form_enabled,
          param: params.form,
          remembered: rememberedImageForm(),
          defaultNew:
            !!this.siteSettings.npn_submissions_new_image_form_default,
        }) === "new",
      resumeDraftId: params.draft ?? null,
      // ?lightroom=<code>: a photograph is on its way from Lightroom.
      lightroomCode: params.lightroom ?? null,
    };
  }
}
