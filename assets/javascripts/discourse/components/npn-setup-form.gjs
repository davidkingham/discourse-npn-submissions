import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import { userPath } from "discourse/lib/url";
import { optionalRequire } from "discourse/lib/utilities";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { goToField } from "../lib/npn-focus-field";
import { townOf } from "../lib/npn-town";
import {
  isConnectionError,
  popupUploadError,
  refuseOversizedUpload,
} from "../lib/npn-upload-size";
import NpnField from "./npn-field";
import NpnUploadZone from "./npn-upload-zone";

// After this long an answer counts as lost. A phone can wait for one on a dead
// connection for minutes.
const SAVE_TIMEOUT_MS = 30000;

// Profile setup form — a native port of the old "Fill Out Your Profile" Custom
// Wizard. All fields are optional. It writes straight to the user's core
// profile via Discourse's own endpoints (no plugin backend):
//   - avatar: POST /uploads.json (upload_type=avatar) then PUT /u/:username/preferences/avatar/pick
//   - bio / website: PUT /u/:username
//   - location: geo_location user custom field → PUT /u/:username
//
// The location field is an OPTIONAL integration with discourse-npn-locations:
// its LocationSelector is resolved lazily via optionalRequire so the submissions
// plugin never hard-fails to load when that plugin is absent or disabled. The
// field only renders when both the module resolves and location_enabled is on.
//
// The user model is loaded with full details by routes/setup.js, so existing
// values are prefilled and this reads as "edit my profile", not a blank wizard.
export default class NpnSetupForm extends Component {
  @service currentUser;
  @service dialog;
  @service siteSettings;

  @tracked website;
  // Geocoded location object ({ address, lat, lon, ... }) or null. Persisted as
  // the `geo_location` user custom field owned by discourse-npn-locations.
  @tracked geoLocation = null;
  // Why Save can't store what the location box holds, if it can't: "not_picked"
  // for words that aren't a picked place, "not_found" when the look-up of a
  // picked one failed.
  @tracked placeProblem = null;
  @tracked bio;
  // Preview URL for a freshly uploaded avatar; null until one is chosen.
  @tracked newAvatarUrl = null;
  @tracked avatarUploadId = null;
  @tracked uploading = false;
  @tracked saving = false;
  // The answer to Save, shown until something is changed again: under the button,
  // or by the location when that couldn't be saved with the rest.
  @tracked saved = false;
  // Whether something was changed since Save was pressed, so that words typed
  // while it's under way aren't called saved.
  #changed = false;
  // The location is only sent when it was changed here. The location prompt is on
  // this page too, and Save would take back what was just saved there.
  #placeChanged = false;
  // The member's saved location when it was last changed here.
  #placeBefore = null;
  // The town of each place that was picked here, by the object that
  // LocationSelector handed over. It can hand over the same one twice.
  #towns = new WeakMap();

  constructor() {
    super(...arguments);
    const user = this.args.user;
    this.website = user?.website || "";
    // The user serializer (from discourse-npn-locations) returns geo_location
    // already parsed into an object, or null.
    this.geoLocation = user?.geo_location || null;
    // NpnField is a controlled DEditor bound to `@value={{this.bio}}`, so
    // assigning the tracked value here seeds the editor — no DOM write needed.
    this.bio = user?.bio_raw || "";
  }

  #markChanged() {
    this.#changed = true;
    this.saved = false;
  }

  #markPlaceChanged() {
    this.#placeChanged = true;
    this.#placeBefore = this.currentUser.geo_location;
    this.#markChanged();
  }

  // What the upload-size helpers need to check a file and explain a refusal.
  get #uploadServices() {
    return { dialog: this.dialog, siteSettings: this.siteSettings };
  }

  // Avatar uploads are pointless if the site forces avatars from an external
  // source — hide the field rather than letting pick_avatar 422.
  get avatarEditable() {
    return !(
      this.siteSettings?.discourse_connect_overrides_avatar ||
      this.siteSettings?.auth_overrides_avatar
    );
  }

  get avatarPreviewUrl() {
    if (this.newAvatarUrl) {
      return this.newAvatarUrl;
    }
    const template = this.args.user?.avatar_template;
    if (template) {
      return getURL(template.replace("{size}", "120"));
    }
    return null;
  }

  get busy() {
    return this.uploading || this.saving;
  }

  get allSaved() {
    return this.saved && !this.placeProblem;
  }

  // The list of matches opens under the box, so this goes above it.
  get locationProblem() {
    return (
      this.saved &&
      this.placeProblem &&
      i18n(`npn_submissions.setup.fields.location.${this.placeProblem}`)
    );
  }

  // Someone who hasn't introduced themselves yet goes on to do that. The next
  // step is then the main button, and Save steps back.
  get showNext() {
    return this.allSaved && !!this.args.user?.npn_invite_introduction;
  }

  @action
  updateWebsite(event) {
    this.website = event.target.value;
    this.#markChanged();
  }

  // The LocationSelector component from discourse-npn-locations, or undefined if
  // that plugin isn't loaded. Resolved via the loader (not a static import) so a
  // missing plugin can't break this module.
  get locationSelector() {
    return optionalRequire(
      "discourse/plugins/discourse-npn-locations/discourse/components/location-selector"
    );
  }

  // True only when the locations plugin is loaded AND enabled. If it is missing,
  // or installed but disabled, hide the field rather than render a selector
  // backed by an unavailable /locations/search endpoint.
  get locationEnabled() {
    return !!(this.siteSettings?.location_enabled && this.locationSelector);
  }

  // LocationSelector emits the full geo object on pick, or undefined/{} on clear.
  @action
  onLocationChange(location) {
    this.#markPlaceChanged();
    if (!location || Object.keys(location).length === 0) {
      this.geoLocation = null;
      this.placeProblem = null;
      return;
    }
    if (!this.#towns.has(location)) {
      this.#towns.set(location, townOf(location));
    }
    this.geoLocation = this.#towns.get(location);
    this.placeProblem = this.geoLocation ? null : "not_picked";
    if (this.geoLocation) {
      // LocationSelector goes on to show the object it handed over, and its box
      // should say what will be saved.
      location.address = this.geoLocation.address;
    }
  }

  // LocationSelector says nothing about words that are typed and not picked, so
  // read them from its box.
  @action
  onLocationInput(event) {
    const typed = event.target.value.trim();
    this.placeProblem =
      typed && typed !== this.geoLocation?.address ? "not_picked" : null;
    this.#markPlaceChanged();
  }

  @action
  updateBio(event) {
    this.bio = event.target.value;
    this.#markChanged();
  }

  // --- Avatar ---------------------------------------------------------------

  @action
  async addAvatarFiles(files) {
    const file = files[0];
    if (!file) {
      return;
    }
    if (refuseOversizedUpload(file, this.#uploadServices)) {
      return;
    }
    const formData = new FormData();
    formData.append("upload_type", "avatar");
    formData.append("file", file);
    this.uploading = true;
    this.#markChanged();
    try {
      const upload = await ajax("/uploads.json", {
        type: "POST",
        data: formData,
        processData: false,
        contentType: false,
        ignoreUnsent: false,
      });
      if (upload) {
        this.avatarUploadId = upload.id;
        this.newAvatarUrl = upload.url;
      }
    } catch (e) {
      popupUploadError(e, file, this.#uploadServices);
    } finally {
      this.uploading = false;
    }
  }

  @action
  removeAvatar() {
    this.avatarUploadId = null;
    this.newAvatarUrl = null;
    this.#markChanged();
  }

  // --- Save -----------------------------------------------------------------

  @action
  async save(event) {
    event?.preventDefault();
    if (this.busy) {
      return;
    }
    this.saving = true;
    this.saved = false;
    this.#changed = false;
    if (this.placeProblem === "not_found") {
      this.placeProblem = null; // Save looks it up again.
    }
    try {
      // Avatar first so a failure here doesn't leave the profile half-saved
      // with no clear cause.
      if (this.avatarUploadId) {
        const url = this.newAvatarUrl;
        const picked = await this.#put("/preferences/avatar/pick", {
          upload_id: this.avatarUploadId,
          type: "custom",
        });
        if (!picked) {
          return;
        }
        this.avatarUploadId = null;
        // The forum's own address for it comes with the next page load. Until
        // then this one keeps the member from being asked for a photo.
        this.currentUser.set("avatar_template", url);
        // It's no longer a new one that can be taken out of the form.
        this.args.user.set("avatar_template", url);
        this.newAvatarUrl = null;
      }

      const data = { bio_raw: this.bio, website: this.website };

      // Persist the geocoded location as the `geo_location` user custom field,
      // mirroring discourse-npn-locations: a JSON string when set, "" to clear.
      // The locations plugin's server modifier validates and stores it; we just
      // send custom_fields through core's PUT /u/:username. While the box holds
      // words that aren't a picked place, the stored one stays as it is.
      // So does one that the location prompt saved after the box was emptied.
      const picked = this.geoLocation;
      const emptied =
        !picked && this.currentUser.geo_location === this.#placeBefore;
      let savesPlace =
        this.#placeChanged && !this.placeProblem && (!!picked || emptied);
      let place = picked;
      if (savesPlace && picked) {
        place = await this.#findTown(picked);
        if (!place) {
          savesPlace = false;
          if (this.geoLocation === picked) {
            // Unless other words were typed meanwhile.
            this.placeProblem ??= "not_found";
          }
        }
      }
      if (savesPlace) {
        data.custom_fields = {
          geo_location: place ? JSON.stringify(place) : "",
        };
      }

      if (!(await this.#put(".json", data))) {
        return;
      }
      if (savesPlace) {
        if (this.#placeBefore === this.currentUser.geo_location) {
          // The box may have been emptied meanwhile, and the next Save has to
          // know that nobody else changed the place.
          this.#placeBefore = place;
        }
        // The location prompt of discourse-npn-locations goes by this.
        this.currentUser.set("geo_location", place);
        if (this.geoLocation === picked && !this.placeProblem) {
          this.#placeChanged = false;
        }
      }

      this.saved = !this.#changed;
    } catch (e) {
      if (this.isDestroying) {
        return; // The member has left, and the form's words with them.
      }
      if (isConnectionError(e)) {
        this.dialog.alert(i18n("npn_submissions.setup.connection_lost"));
      } else {
        popupAjaxError(e);
      }
    } finally {
      this.saving = false;
    }
  }

  // Resolves to the town with its `lat` and `lon`, or null when there's none.
  async #findTown(place) {
    const town = townOf(place);
    if (!town || town.lat) {
      return town;
    }
    const answer = await ajax("/locations/search", {
      data: { request: { query: town.address } },
      ignoreUnsent: false,
      timeout: SAVE_TIMEOUT_MS,
    });
    const match = answer?.locations?.find((found) => found?.lat);
    return match ? { ...town, lat: match.lat, lon: match.lon } : null;
  }

  // Core's user.save() and user.pickAvatar() never settle when the connection
  // drops, see isConnectionError(). Resolves to nothing when the member turns out
  // to be signed out, and core says so.
  #put(path, data) {
    return ajax(userPath(`${this.args.user.username_lower}${path}`), {
      type: "PUT",
      data,
      ignoreUnsent: false,
      timeout: SAVE_TIMEOUT_MS,
    });
  }

  // The list of matches opens as its box takes the focus.
  revealLocation() {
    goToField(".npn-setup-form__location-field");
  }

  // Save is at the bottom of a phone's screen, so its answer starts below it.
  revealSaved(element) {
    element.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }

  <template>
    <form class="npn-image-form npn-setup-form" {{on "submit" this.save}}>
      <header class="npn-image-form__intro">
        <h2>{{i18n "npn_submissions.setup.intro.title"}}</h2>
        <p class="npn-image-form__lead">
          {{i18n "npn_submissions.setup.intro.lead"}}
        </p>
      </header>

      {{! Avatar — optional }}
      {{#if this.avatarEditable}}
        <div class="npn-image-form__field npn-setup-form__avatar-field">
          <label>
            {{i18n "npn_submissions.setup.fields.avatar.label"}}
            <span class="npn-optional">{{i18n
                "npn_submissions.form.optional"
              }}</span>
          </label>
          <p class="npn-help">{{i18n
              "npn_submissions.setup.fields.avatar.help"
            }}</p>

          {{#if this.avatarPreviewUrl}}
            <div class="npn-image-form__image-row">
              <div class="npn-image-form__thumb npn-setup-form__avatar-thumb">
                <img src={{this.avatarPreviewUrl}} alt="" />
              </div>
              {{#if this.newAvatarUrl}}
                <DButton
                  @icon="trash-can"
                  @action={{this.removeAvatar}}
                  @title="npn_submissions.form.images.remove"
                  @ariaLabel="npn_submissions.form.images.remove"
                  class="btn-flat"
                />
              {{/if}}
            </div>
          {{/if}}

          <NpnUploadZone
            @accept="image/*"
            @disabled={{this.busy}}
            @label={{i18n "npn_submissions.setup.fields.avatar.upload_label"}}
            @onFiles={{this.addAvatarFiles}}
          />
        </div>
      {{/if}}

      {{! Website — optional }}
      <div class="npn-image-form__field">
        <label for="npn-setup-website">
          {{i18n "npn_submissions.setup.fields.website.label"}}
          <span class="npn-optional">{{i18n
              "npn_submissions.form.optional"
            }}</span>
        </label>
        <p class="npn-help">{{i18n
            "npn_submissions.setup.fields.website.help"
          }}</p>
        <input
          id="npn-setup-website"
          type="text"
          value={{this.website}}
          {{on "input" this.updateWebsite}}
        />
      </div>

      {{! Location — optional, geocoded via discourse-npn-locations }}
      {{#if this.locationEnabled}}
        <div class="npn-image-form__field npn-setup-form__location-field">
          <label>
            {{i18n "npn_submissions.setup.fields.location.label"}}
            <span class="npn-optional">{{i18n
                "npn_submissions.form.optional"
              }}</span>
          </label>
          <p class="npn-help">{{i18n
              "npn_submissions.setup.fields.location.help"
            }}</p>
          {{#if this.locationProblem}}
            <p
              class="npn-field__error"
              role="alert"
              {{didInsert this.revealLocation}}
            >{{this.locationProblem}}</p>
          {{/if}}
          <this.locationSelector
            {{on "input" this.onLocationInput}}
            @location={{this.geoLocation}}
            @onChangeCallback={{this.onLocationChange}}
            @showType={{false}}
            @coarse={{true}}
            @placeholder={{i18n
              "npn_submissions.setup.fields.location.placeholder"
            }}
          />
        </div>
      {{/if}}

      {{! Bio — optional }}
      <NpnField
        @fieldId="npn-field-bio"
        @label={{i18n "npn_submissions.setup.fields.bio.label"}}
        @help={{i18n "npn_submissions.setup.fields.bio.help"}}
        @optional={{true}}
        @value={{this.bio}}
        @onChange={{this.updateBio}}
      />

      <div class="npn-image-form__actions">
        <DButton
          @label="npn_submissions.setup.save"
          @action={{this.save}}
          @disabled={{this.busy}}
          @isLoading={{this.saving}}
          class={{if this.showNext "btn-default" "btn-primary"}}
        />
      </div>

      {{! Always here, since a screen reader only reads what is added to a
        region that it already knows. }}
      <div role="status">
        {{#if this.allSaved}}
          <div class="npn-setup-form__saved" {{didInsert this.revealSaved}}>
            <p>
              {{dIcon "check"}}
              {{i18n "npn_submissions.setup.saved"}}
            </p>
            {{#if this.showNext}}
              <a
                href={{getURL "/submit?type=introduction"}}
                class="btn btn-primary"
              >
                {{i18n "npn_submissions.setup.next_introduction"}}
              </a>
            {{/if}}
          </div>
        {{/if}}
      </div>
    </form>
  </template>
}
