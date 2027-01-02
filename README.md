# discourse-npn-submissions

A Discourse plugin that provides modern, guided submission flows for Nature
Photographers Network (NPN) critique content, replacing the previous Custom
Wizard setup. Every submission creates a **normal Discourse topic** in a
configured category, so nothing about reading, replying, moderation, search, or
backup changes.

## Purpose

Six submission flows, all served from a single focused workspace at `/submit`:

| Flow | URL | Posts to |
| --- | --- | --- |
| Image for Critique | `/submit?type=image` | critique category |
| Weekly Challenge | `/submit?type=weekly_challenge` | critique category (auto-tagged) |
| Project for Critique | `/submit?type=project` | project category (auto-tagged) |
| Introduction | `/submit?type=introduction` | introduction category |
| New Members Area image | `/submit?type=new_member_image` | new-member-image category |
| Help / Support | `/submit?type=help` | help category |

Weekly Challenge is the Image Critique flow in a context mode (different intro
copy, a weekly panel, and an auto-applied tag) — not a separate form. Project
Critique supports three methods: uploaded images, a PDF, or an external URL.

The last three are **lighter-weight** flows. **Introduction** and **Help** are
onboarding/support posts, not critiques — they're deliberately kept out of the
daily critique limit and the critique-style/feedback-focus machinery. The **New
Members Area image** is a gentle, low-pressure way for newer members to share a
single nature image and invite basic feedback ("About This Image" + "Feedback
Welcome", no critique style, no tags). It stays out of the daily limit too, but
it **is** annotatable in the critique workspace — see [Critique-workspace
integration](#critique-workspace-integration).

Features: draft save/restore, debounced autosave, live preview modal,
drag-and-drop upload/reorder, per-image notes, Technical Details with a method
selector (enter text / upload a metadata screenshot / both) and quick templates,
a once-per-local-day submission limit, managed-category composer blocking, and an
admin troubleshooting dashboard.

There is always a box to write in. Discourse loads its rich editor as a separate
file, and on a bad connection that file can get lost. The form then shows the
plain Markdown box instead, with one line that says so. The member's own choice
of editor stays as it is.

## Installation

Standard Discourse plugin install:

```
cd /var/discourse
# add to containers/app.yml under hooks/after_code:
#   - git clone https://github.com/davidkingham/discourse-npn-submissions.git
./launcher rebuild app
```

### Dependencies

The profile **Setup** page (`/setup`) uses the geocoded location selector from
[`discourse-npn-locations`](https://github.com/davidkingham/discourse-npn-locations).
That plugin must be **installed and enabled** (`location_enabled` on) — the setup
form imports its `LocationSelector` component and stores the town of the chosen
place in the `geo_location` user custom field that plugin owns. If `location_enabled` is off,
the location field is hidden; the rest of the setup page still works.

For local dev, clone into `plugins/` and restart `ember-cli` + `unicorn`/`puma`.

## Configuration

All settings live under **Admin → Settings → Plugins** (filter: `npn`). The
plugin does nothing until `npn_submissions_enabled` is on.

### Required before first use

| Setting | What to set |
| --- | --- |
| `npn_submissions_enabled` | Turn on. |
| `npn_submissions_allowed_groups` | Group(s) allowed to submit. **Defaults to `42`** — change this to your real members group id, or no one (except admins) can submit. |
| `npn_submissions_critique_category_id` | Category for Image Critique + Weekly Challenge topics. |
| `npn_submissions_project_category_id` | Category for Project Critique topics. |
| `npn_submissions_introduction_category_id` | Category for Introduction topics. |
| `npn_submissions_new_member_image_category_id` | Category for New Members Area image topics. |
| `npn_submissions_help_category_id` | Category for Help / Support topics. |
| `npn_submissions_managed_category_ids` | Categories where non-admins may **not** create topics via the normal composer (each category served by a submission flow). |
| `npn_submissions_weekly_challenge_tag` | Tag auto-applied to Weekly Challenge submissions. Must already exist. |
| `npn_submissions_project_tag` | Tag auto-applied to Project submissions. Must already exist. |

If a target category setting is blank or points at a missing category, submission
fails with a clear 422 ("No target category is configured…") rather than posting
to the wrong place.

### Optional

| Setting | Default | Purpose |
| --- | --- | --- |
| `npn_submissions_descriptive_tag_group` | "" | Restrict the user's descriptive-tag picker to a tag group. |
| `npn_submissions_ai_tag_suggestions_enabled` | `false` | When a member adds a photograph to the Image Critique / Weekly Challenge form (classic or photo-first), suggest descriptive tags under the tag picker. The photograph is looked at by the NPN tag suggester, a small service on the forum's own server (see [`tagger/`](tagger/README.md)); it is not sent to any outside service. Suggestions come only from existing tags (the descriptive tag group when set, else the 150 most-used tags, minus the weekly challenge and project tags). Nothing is applied until the member taps a suggestion. |
| `npn_submissions_tag_suggester_url` | "" | Address of the tag suggester, e.g. `http://172.17.0.1:8765`. Blank turns suggestions off. |
| `npn_submissions_ai_tag_suggestions_max` | `3` (1–10) | Most tags suggested per photograph. |
| `npn_submissions_ai_tag_suggestions_daily_limit` | `30` (1–500) | Suggestion requests per member per day; over the limit the form quietly shows none. |
| `npn_submissions_enforce_daily_limit` | `true` | One **critique** submission per user per local calendar day (the three critique types share the limit; Introduction / New Members Area image / Help are exempt; admins bypass; moderators do not). |
| `npn_submissions_max_single_images` | `5` (1–10) | Max images on an Image Critique. |
| `npn_submissions_min_project_images` | `6` (1–50) | Recommended minimum project images (warn-only). |
| `npn_submissions_max_project_images` | `12` (2–50) | Max main project images. |
| `npn_submissions_max_image_size_mb` | `8` (1–50) | Max upload size. |
| `npn_submissions_downsample_threshold_mb` | `3` (1–50) | Guidance-only threshold shown to users (not enforced server-side). |
| `npn_submissions_new_image_form_enabled` | `true` | Offer the photo-first image form (see [Photo-first image form](#photo-first-image-form)). Off withdraws the form and its links. |
| `npn_submissions_new_image_form_default` | `true` | Open the photo-first form by default; members can switch back and their choice is remembered in their browser. Off makes the classic form the default. |
| `npn_submissions_new_image_form_feedback_category_id` | "" | Category for the new form's "Tell us what you think" link, which opens a new topic titled "Feedback on the new submission form" there. Blank lets the member pick the category. |
| `npn_submissions_lightroom_groups` | `1` (admins) | Who can send a photograph to the form from Lightroom Classic (see [Photographs from Lightroom](#photographs-from-lightroom)). They need the submit permission too. |
| `npn_submissions_export_guide_url` | "" | "How to export" help link. |
| `npn_submissions_critique_guide_url` | "" | Critique guide help link. |
| `npn_submissions_project_guidelines_url` | "" | Project guidelines help link. |
| `npn_submissions_weekly_challenge_url` | "" | Human-facing Weekly Challenge page. Used as the panel link, and as the fallback panel when WordPress sync is unavailable. |
| `npn_submissions_trial_url` | NPN checkout (plan 80322) | Where the "Start a 14-day trial" button sends visitors who open `/submit` without signing in. Blank hides the button; Sign in still shows. |
| `npn_submissions_guest_line` | What NPN is, the trial and the price | The line under the first post of every topic, for readers who aren't signed in. Holds the price, trial length and card wording, so keep it the same as the Pricing page. Blank removes the line. |
| `npn_submissions_guest_line_url` | Pricing page, with `?from=forum-topic` | Where that line's "See what's included" link goes. The `from` marker makes the visits countable in Google Analytics without replacing how the visitor first found the forum, which a `utm_` tag would. Blank shows the line without a link. |
| `npn_submissions_member_hub_url` | Main site sign-in, landing on the Member Hub | Where "Open your Member Hub" sends signed-in accounts that open `/submit` without posting rights (free, lapsed, Nature Vision-only). The forum can't tell those apart, and the Member Hub shows each one its own next step (trial, renewal, or adding NPN). Blank shows only the old "no permission" line. |
| `npn_submissions_contact_url` | Main site Contact page | Where "Write to us" goes on `/submit?type=help`, for people who can't post there: visitors who aren't signed in, and accounts without a membership. The help form stays closed to them. Blank shows them the same notice as for any other type. |
| `npn_submissions_weekly_challenge_api_url` | "" | WordPress REST endpoint for the current challenge (see [Weekly Challenge sync](#weekly-challenge-sync)). Leave blank to disable sync and use the static panel. |
| `npn_submissions_weekly_challenge_cache_minutes` | `30` (1–1440) | How long to cache the fetched challenge data. |
| `npn_submissions_image_set_challenge_ids` | "" | Weekly Challenge ids (the ID on the Weekly Challenges admin page) that ask for a set of images, like the year-end challenge. While one of them is the current challenge, its entry form takes a set of images (min/max below) instead of one photograph, with no "variation or comparison" option, no "Main" badge, and images numbered in the post. Entries keep these rules when edited later. |
| `npn_submissions_image_set_min_images` | `3` (1–20) | Fewest images an image-set entry needs. |
| `npn_submissions_image_set_max_images` | `10` (1–20) | Most images an image-set entry can have. |
| `npn_submissions_site_support_url` | "" | Site support help link. |

> Note: the expected name `npn_submissions_allowed_group_id` from earlier specs
> is implemented as `npn_submissions_allowed_groups` (a group list supporting
> more than one group).

### Photographs over the upload limit

Discourse halves the width and height of an image over its own `max_image_size_kb`
setting, and stores that file in place of the upload. Since October 2026 it saves
a halved JPEG at quality 75 with a quarter of the colour detail. While this plugin
is enabled, a halved JPEG is saved at quality 95 with full colour detail, or 90
when 95 would still be over the limit. If neither fits, or anything goes wrong,
Discourse saves it as it does without the plugin. Discourse still converts halved
images to sRGB. See `lib/extensions/halved_photograph_extension.rb`, which can be
deleted once Discourse sets a quality itself: its spec fails when that happens.

### Tags / categories to create first

- The weekly-challenge tag and project tag (auto-applied) must exist; the plugin
  never creates tags. Users must still pick at least one descriptive tag.
- Add the critique and project categories to `npn_submissions_managed_category_ids`
  so they can only be posted to through `/submit`.

### Weekly Challenge sync

The Weekly Challenge panel, the post preview, and the submitted post all show
the current challenge (title + dates). It is read from two places, in order:

1. **The forum's own list.** When the `discourse-npn-weekly-challenge` plugin is
   installed and enabled (`npn_weekly_challenges_enabled`), the current
   challenge comes straight from its registry
   (`DiscourseNpnWeeklyChallenge::Registry.current`). No HTTP request, no
   setting to fill in. This is how production runs:
   `npn_submissions_weekly_challenge_api_url` is blank there.
2. **The HTTP endpoint** in `npn_submissions_weekly_challenge_api_url`, as a
   fallback: used when that plugin is missing or disabled, has no started
   challenge, or raises.

Both give the same normalized shape and the same challenge id (stored on the
topic as `npn_wordpress_challenge_id`), so entries group under the same
challenge whichever source answered. From the forum's list the dates line is
written from the challenge's start and end in Pacific time, in the form the
endpoint used (`6/7/26 - 6/13/26`).

When neither source has a challenge, everything falls back to the static panel
and the human-facing `npn_submissions_weekly_challenge_url` link, and
submission is never blocked.

Settings for the HTTP fallback (leave the API URL blank when the weekly
challenge plugin is enabled):

| Setting | Value |
| --- | --- |
| `npn_submissions_weekly_challenge_api_url` | `https://www.naturephotographers.network/wp-json/wp/v2/weekly-challenge?per_page=1&orderby=date&order=desc` |
| `npn_submissions_weekly_challenge_url` | The normal Weekly Challenge page on the site (human-facing). |

The endpoint is the `weekly-challenge` custom post type, sorted newest-first and
limited to one result, so it returns the latest **published** challenge. Weekly
Challenge posts are scheduled to publish each Sunday; scheduled-but-unpublished
posts do not appear in the REST feed, so the panel automatically rolls over to
the new challenge when WordPress publishes it.

How the response is read:

- The array is unwrapped and the **first** item is used.
- `acf.wc_title` → title, `acf.wc_dates` → dates, `acf.wc_description` → description.
- The post's `link` → the "View full challenge" URL.
- Flat `wc_*` fields and a pre-normalized `title`/`dates`/`description`/`url`
  shape are also accepted as fallbacks.
- An empty array, missing ACF fields, malformed JSON, or a failed request all
  degrade gracefully (last cached value, then the static panel).

Notes:

- The fetch is **server-side only**, SSRF-protected, with a short timeout, and
  cached for `npn_submissions_weekly_challenge_cache_minutes` (default 30). The
  browser never calls WordPress.
- Text from WordPress is decoded and stripped to plain text before display.
- `wc_description` is shown in the panel but is intentionally **not** inserted
  into the submitted post (the post identifies the challenge; it doesn't repeat
  the full prompt).
- Changing the API URL clears the cache automatically. Within a cache window the
  panel, preview, and submitted post always show the same challenge.

## Header link setup (theme component)

Point the "Create Post" dropdown (or header buttons) at the routes:

- **Image for Critique** → `/submit?type=image`
- **Weekly Challenge** → `/submit?type=weekly_challenge`
- **Project for Critique** → `/submit?type=project`
- **Introduction** → `/submit?type=introduction`
- **New Members Area image** → `/submit?type=new_member_image`
- **Help / Support** → `/submit?type=help`
- **Start a Discussion** → keep the existing Discourse composer (a non-managed
  category)

For the New Members Area image and Introduction flows, the category-scoped CTA
buttons also render automatically on the corresponding category index pages
(gated on the matching `*_category_id` setting), so members don't have to find
the header link.

Remove any old Custom Wizard links. Because the managed categories are locked,
the normal composer will refuse new topics there for non-admins, so the only way
in is the submission flow.

## Critique-workspace integration

On success, every submission attaches a small, normalized bag of **topic custom
fields** (via `TopicMetadata`) that sibling plugins read — chiefly
[`discourse-npn-critique-reply`](https://github.com/davidkingham/discourse-npn-critique-reply),
which renders the visual critique workspace on submission topics. This plugin
owns the *original*-image references; the revised-image plugin owns revisions.

The contract is the shared `npn_*` field naming (there are no direct API calls
between the plugins):

- `npn_submission_type` + `npn_submission_schema_version` mark a topic as a
  submission — the presence signal the critique workspace keys off.
- `npn_original_primary_image_upload_id` / `npn_original_image_upload_ids` /
  `npn_original_primary_image_url` (+ `npn_critique_image_version_schema`,
  `npn_original_image_count`) put the submitted image(s) on the workspace's
  full-resolution annotation surface. Written for the **image-critique types**
  (`image`, `weekly_challenge`, `project`) **and New Members Area images** —
  `Submission::IMAGE_VERSION_TYPES`. Introduction/Help have no annotatable image
  and stay off this surface.
- The photographer's structured prose (`about_this_image`, `feedback_requested`,
  `technical_details`, …) is exposed live on the `topic_view` serializer (never
  shadowed into custom fields) so the workspace can pin the "Feedback Requested"
  ask. The New Members Area form stores its ask under the `feedback` key (its
  heading is "Feedback Welcome"); `npn_feedback_requested` falls back to it, so
  the pinned ask populates for new-member images too.
- `npn_feedback_focus` (`artistic_expressive`, `technical_help`,
  `artistic_technical`) drives the workspace's guidance. For Artistic /
  Expressive image submissions the workspace and the regular reply composer
  ask critics to start with how the image feels. This plugin does its half in
  the generated post: `PostBuilder::FOCUS_DESCRIPTORS` adds one line under the
  Feedback Focus row of the guidance block ("Please respond to how the image
  feels and what it communicates…"). Only Artistic has a descriptor; it applies
  to new and form-edited posts, and existing posts keep their text. The form's
  Artistic card is worded to match: composition and processing stay in scope,
  in service of the mood.

Net effect: **New Members Area images receive the same critique workspace as
regular critiques** — full-resolution canvas and pinned ask — while remaining
outside the daily limit and critique-style flow. The critique plugin still has
its own enable/category/group gates; if its `npn_critique_reply_enabled_category_ids`
is restricted rather than empty, add the New Members Area category to that list.

## Project sequences (Suggest a sequence)

Image-method project topics get tools for talking about image ORDER without
a list of bare numbers:

- **Project strip.** Replying on a project shows a numbered thumbnail strip
  (originals `Image 1…`, alternates `Alt A1…`) at the top of the composer.
  It can be collapsed, and the choice is remembered per browser.
- **Suggest a hang.** Available from the strip, from the composer
  toolbar's film icon, and in the critique workspace (where it takes the
  project wall's place in the left pane). It starts from the photographer's
  hang (`components/npn-hang-suggester.gjs`, built on the hang editor): the
  critic reorders (select a print and move it, or type `9, 8, 7, 5`), leaves
  prints out, brings in alternates, marks prints strongest ★ / keep ✓ /
  unsure ?, and — for a show or web gallery — changes layout, look and
  sizes. "Add to critique" draws it as one wall image with the marks and a
  "Left out" strip (`createSuggestionImage` in `lib/npn-hang-image.js`) and
  inserts it as a plain image whose alt text spells it out:

  ```
  ![Suggested hang (Option A): 9, 8, 7, 5, A1 · left out 3 · strongest 9 · lead print|690x420](upload://….jpeg)
  ```

  Adding one again under the same name replaces the image the critic added
  earlier in that session (matched by its upload, so a quoted or unrelated
  suggestion is never touched). "Add to critique" stays off until something
  differs from the photographer's version. The wording follows the
  goal: a book or magazine gets "Suggest a sequence" (no look controls), a
  LensWork / On Landscape submission "Suggest a selection" (no order).
  Helpers: `lib/npn-hang-suggestion.js`. Deliberately no wrapper markup, so
  the rich text editor handles it natively; selecting the image line in the
  Markdown editor and clicking the button again reopens it (older
  "Suggested sequence" images too).
- **True-proportion tiles.** The OP's Project Overview shows every image at the same height and its natural width, so panos,
  verticals and squares read at a glance. This is CSS only, so older project
  posts pick it up too.

- **Hang your show.** The project form has a hang editor
  (`components/npn-hang-editor.gjs`): one line / rows / lead print, wall,
  mat (and its width), frame, inches or cm. Each print is sized by dragging
  its corner grip or with – / +; sizes snap to standard long edges
  (`PRINT_SIZES`) and show live ("16 × 20 in"). Shift-click selects several;
  "Make all prints this size" matches them. A floor line and bench give
  scale, prints hang on a 57" centerline, and the readout shows the hang's
  width. Goals without physical prints (web, magazine/publication, book)
  hide sizing. Saved as `data.hang` (sizes keyed by upload id, see
  `lib/discourse_npn_submissions/project_hang.rb`). Like the images, the hang
  is locked once others reply (`Editor.media_signature`).
- **Images in each row.** The Rows layout works out its rows from the prints'
  widths (about five per row at most) and does so again whenever an image is
  added. The photographer can set the count for each row instead, with – / +
  ("Automatic" goes back). Saved on the hang as `row_counts` (`[4, 3, 4]`);
  images added later join the last row (`fitRowCounts` in
  `lib/npn-wall-layout.js`). On a phone, set rows keep their arrangement and
  scroll sideways when a row has more than three images.
- **Book spreads.** For a Book goal the same section becomes "Plan Your
  Spreads": the images, in order, laid out spread by spread. Tap an image to
  put it on the left page, the right page or across both, pair it with the
  next image, or use it (or an alternate) as the cover; choose a portrait,
  square or landscape book. Saved on the hang as `book_format`, `cover`
  (upload id) and `spreads` (`[{ ids: [a, b] } | { ids: [a], side }]`);
  spreads follow the image order, so a saved pair is kept only while its
  two images are still consecutive (`resolveBook`, `layoutBook` in
  `lib/npn-wall-layout.js`). Critics of a book project get "Suggest
  spreads": the same pages in their tool, with the alt text spelling out the
  book (`… · facing 1+2 · across 3 · left page 5 · cover A1`).
- **Proposed orders.** For a show, a web gallery or a magazine project, the
  photographer can propose up to two alternative orders next to the main one
  ("Option A / B / C", renameable): the hang editor's Order tabs show the
  wall in each; an alternative is rearranged by typing `9, 8, 7 …` or with
  the move buttons. Saved on the hang as `order_name` and
  `orders: [{ name, ids }]`; an alternative only counts while it is a
  rearrangement of exactly the current images (`resolveOrders`). Each gets
  its own drawn picture (`hang_order_image_upload_ids`), placed after the
  main one in the post so email readers can compare; on the site the wall
  shows them as tabs. Print numbers are always the main order's.
- **Salon hang.** A physical show has a fourth layout, "Salon": every print
  placed by hand. It starts from where the prints hang in the current layout;
  drag a print to move it (a selected group moves together), and it snaps to
  the 57" centerline and to its neighbours' centres, edges and a 5" gap, with
  guide lines while dragging. Arrow keys nudge an inch (five with Shift).
  Saved on the hang as `positions` (`{ upload id: [x, y] }`: the print's
  centre in inches from the wall's left edge and above the floor;
  `layoutFree`, `snapPosition`). Proposed orders aren't offered for a salon
  hang, and on phones the post still shows rows of three.
- **The hang in the post.** On preview/submit/edit the browser draws the hang
  as one image (`lib/npn-hang-image.js`), uploads it, and the post builder
  puts it inside the project block as "The Exhibition"
  (`div.npn-project-hang`) instead of the Project Overview grid, so emails,
  previews and the topic thumbnail show the real hang. If drawing fails the
  grid is used.
- **Hangs in revisions.** A project revision (discourse-npn-revised-critique)
  carries its own hang and wall picture; `npn_project_images.hang` follows
  the latest revision's. That plugin uses `ProjectPostBuilder.hang_markup`,
  `ProjectHang.normalize`, and the builder service's `hangEditor` /
  `drawHangImage`.
- **Exhibition wall.** On the site, the photographer's hang is mounted over
  that image (or over the Overview grid on earlier posts, or at the top of
  older posts): framed, matted, numbered prints at their real sizes, the
  width readout, alternates on a panel at the same scale, tap to view large.
  On phones more than three prints hang in rows of three. Posts without a
  saved hang use the presentation goal's default look. Maths:
  `lib/npn-wall-layout.js` (inches); drawing: `components/npn-hang-wall.gjs`.
- **Walk the wall.** Full-screen walk along the wall
  (`components/npn-wall-walk.gjs`): current print centred, neighbours at the
  edges, arrow keys / swipe / thumbnail strip, Escape to close.
- **View the project.** The critique workspace's project wall steps through
  the images full-screen, in order, using Discourse's lightbox
  (`lib/npn-project-viewer.js`).
- **Requested feedback types.** The project form has an optional "What
  feedback would help most?" (overall cohesion, sequence, edit, individual
  images). Stored as `data.feedback_types`, written to the topic as
  `npn_project_feedback_types`, shown in the post under Feedback Requested,
  and included in `npn_project_images.feedback_types` so the workspace can
  put the matching tools first.

- **Older project topics (tag fallback).** Topics tagged
  `npn_submissions_project_fallback_tag` (default `project`) that have no
  submission record still get these tools, with images read from the first
  post (`lib/discourse_npn_submissions/project_post_images.rb`). It handles
  the live formats: the current Image Sequence, revised posts (ignores the
  "Original Submission" copy and revision blocks), the older masonry form
  (uses "Individual Images" once, matched by the sha1 in full URLs), and a
  leading cover image. Alternates come from an "Alternate Images" section.
  Fewer than two images means no tools. Set the setting blank to turn it off.

Data comes from the `npn_project_images` topic-view attribute
(`lib/discourse_npn_submissions/project_images.rb`). **Numbers match the
"Image N" labels the post shows now.** Without a revision that's the
submission order; after a project revision (discourse-npn-revised-critique,
`npn_project_revisions`), `originals` follow the latest revision's order and
replaced images, and `revision` holds its number. `slot_id` stays with an
image across revisions. The tag fallback also reads the presentation goal
from the post's "Presentation Goal" section.

The builder, the step-through viewer and the edit-sheet helpers are on the
`npn-sequence-builder` service. Code that is already
inside a modal (the critique workspace) renders `service.component` inline
instead of calling `open()`, because Discourse shows only one modal at a time.

## Photo-first image form

A second face for Image for Critique and the Weekly Challenge, offered beside
the classic form. It opens by default; the classic form is one link away.

- **Which form opens** (`lib/npn-form-choice.js`, used by `routes/submit.js`):
  the address wins (`/submit?type=image&form=new` or `&form=classic`, same for
  `type=weekly_challenge`), then the form the member last switched to
  (remembered in their browser's local storage), then the site default,
  `npn_submissions_new_image_form_default` (on = the new form).
- **Switching:** the new form has "Back to the classic form" and "Tell us what
  you think" at the top; the classic form shows "Switch to the new form".
  Switching either way saves what has been started, reopens it in the other
  form, and is remembered for next time. If saving fails, the form stays open.
- **What is different:** the photograph is shown large on a dark mat with the
  title as its caption; camera data read from the file is a line under it with
  an "Include in post" tick; tags are tappable when the descriptive tag group
  has 30 tags or fewer; there is one required question, with the feedback focus as three small pills
  above the box and ideas for what to ask tucked under it;
  the story and how-it-was-made boxes are one-line rows until opened; and
  "Ask for first impressions first" replaces the Initial Reaction card, with
  its own open-ended question prompts.
- **Weekly Challenge:** the same form at `type=weekly_challenge`, with this
  week's challenge panel at the top. The ideas list leads with questions about
  the theme, the story row becomes "Your take on the theme", and the summary
  shows the weekly tag the server adds.
- **What is the same:** everything the server sees. The form extends
  `NpnImageForm` and sends the same payload, so posts, drafts, preview, the
  daily limit and "edit with form" are unchanged (editing always opens the
  classic form). The critique style is Standard unless first impressions
  are switched on. The feedback focus is a row of three pills above the
  question (Artistic, Technical, Both) with Both already chosen; Technical
  requires technical details as before, which included camera data satisfies.
- **Going back:** turn `npn_submissions_new_image_form_default` off to make
  the classic form the default again (members who chose the new form keep
  it), or turn `npn_submissions_new_image_form_enabled` off to withdraw the
  new form altogether.

## Raw file behind a photograph

A member can show the unedited raw file, exported as a JPG, with an Image for
Critique or Weekly Challenge entry, and say what they changed and why. It is for
single photographs, so an entry to an image-set challenge doesn't offer it.

- **In the post:** a "See the raw file" button under the finished photograph
  opens both images large, with the note beside them. Images of the same shape
  (within 1.5%) get a slider, others are shown side by side, and the
  photographer can choose the other one. In a post that asks for first
  impressions the button sits inside the hidden notes.
- **Later:** the author (or staff) can add, change or remove it from the same
  place for as long as they can edit the post, also after replies. That leaves
  the post and its edit history alone.
- **Where it lives:** in the submission's `data` (`raw_file_upload_id`,
  `raw_file_note`, `raw_file_compare`) and as an upload with the role `raw_file`.
  It is never in the post's Markdown or in the `npn_original_*` fields, so lists,
  emails, search and the critique workspace only know the finished photograph.
  The topic page gets it as `npn_raw_file`, for signed-in members only, and not
  in a visitor preview. `register_upload_unused` in `plugin.rb` keeps the file
  from Discourse's clean-up.

## Photographs from Lightroom

A test, for admins only until `npn_submissions_lightroom_groups` says otherwise.
[`lightroom/npn.lrplugin`](lightroom/README.md) is a plugin for Lightroom Classic.
"Send to NPN" exports the selected photograph and opens the Image for Critique or
Weekly Challenge form with the photograph, its title and the keywords that match
one of the descriptive tags. The member writes the rest and submits there.

Lightroom never signs in and keeps no key:

1. It makes up a random code and opens `/submit?type=image&lightroom=<code>`.
2. The form, where the member is signed in, tells the forum that it waits for that
   code. Only then does the forum take a photograph under it, one, for 10 minutes.
3. The form fetches the photograph and uploads it like a file chosen by hand, with
   the same checks. Someone who knows the code can put a photograph in the open
   form, and nothing else.

The photograph waits in Redis (8 MB at most) until the form has it. See
`LightroomHandoff`.

## Other submission pages

- **`/submit` chooser** (`npn-submit-chooser.gjs`): cards grouped by intent
  (share your work, say hello, get help), each with an icon and a line saying
  what it is for. The Weekly Challenge card shows this week's theme when
  WordPress sync has one.
- **New Members Area image** and **Introduction** use the photo-first look
  directly, with no opt-in: the photograph on a mat (`npn-photo-stage.gjs`),
  and the second, optional box as a one-line row until wanted. On the New
  Members form the title is the photograph's caption and the question box has
  tappable example questions. What they send to the server is unchanged.

## Drafts and their files

A draft stays until its member posts or discards it. Discourse deletes files that
nothing uses, after two days by default, so the plugin tells it which files the
drafts name: photographs, screenshots, PDFs, pictures of a hang, and files in the
text. They are kept for as long as the draft is. After that, Discourse
deletes those that nothing else uses, as it does with any file.

A new key in a draft's `data` that holds a file has to end in `upload_id` or
`upload_ids`, or its file is deleted.

## Deleted accounts

When an account is deleted, these go with it, for good:

- Everything the forms keep of that member (`MemberCopies`): drafts, the copy of
  each post they sent, captions, and the fields on the topic that hold its
  photographs and captions. What kind of topic it is stays. Discourse deletes the
  files itself, once nothing else uses them. Revisions are up to
  `discourse-npn-revised-critique`.
- What Discourse's AI plugin keeps of them (`MemberAiRecords`): the spam check's
  records of their first posts, which hold their email address if they are from
  before [the change below](#the-ai-spam-check), the requests to the AI service
  for those checks, and requests that they made or that were about one of their
  posts. On a forum without that plugin this does nothing.

Posts are never touched, so the critiques by other members stay, and so do other
members' copies and records. This works too after staff gave the member's first
posts to an account of their own, and while this plugin is turned off. An error
stops the deletion, so that nothing stays behind unnoticed.

When two accounts are merged, the copies go to the one that is left, and the spam
check's records stay until that one is deleted.

Not covered:

- Accounts that were deleted before this was added, and accounts that are
  anonymized.
- An AI record that only names someone else's address or name, as when the member
  had both changed and Discourse doesn't know of it. It is kept when it isn't
  certain that it is theirs.
- What others' records quote. When a new member answers a post, the spam check's
  record of that answer holds up to 500 characters of the post.
- Requests to the AI service about a whole topic, and those of other AI features,
  such as translation, about the first post of a topic that wasn't made with a form,
  once staff gave that post to another account. Discourse deletes these after
  `ai_audit_logs_purge_after_days`.

## The AI spam check

Discourse's AI plugin sends the first posts of new members to an AI service, to
look for spam. By itself it sends much more than the post: the member's email
address, their rough location and internet provider, their profile text, and how
long they read and typed.

This plugin replaces that text with one of its own (`SpamCheckMessage`). It writes
the text from scratch, so nothing that Discourse adds to its own text or renames in
it can go along. It also does this while the plugin is turned off.

The check runs on the first posts of new members (up to three, at trust level 0 or 1,
unless the site settings say otherwise), and again after most edits of theirs.

**NPN's privacy policy and app tell members what is sent. Whoever adds something
here has to change those first.** The same goes for a form that writes more into a
post, since the whole text goes along: today that includes file names, camera
settings and, in a request for help, the browser and device.

| Sent | Why |
|---|---|
| The post, first 5,000 characters, and up to ten links from the rest | It is what the check is about. |
| The topic's title and category | Spam is often off the subject. |
| For an answer, the first 500 characters of the post it answers | Praise that fits any photograph shows only beside what it answers. Left out if that post is hidden or deleted. |
| For a reply, the days since the previous post | Spam likes old topics. It says nothing about the member. |
| The username | It is public beside the post, spam accounts are often named after what they sell, and `MemberAiRecords` needs it to find the record when the account is deleted. |
| The time from joining to the post, and from the post to its last edit | Most spam comes minutes after signing up, or is added to a harmless post later. |
| The beginnings of up to three of their other posts | The same comment under many topics shows only side by side. Nothing from a message or a private category. Replies in members-only topics count. |

| Not sent | Why |
|---|---|
| Email address, also the part after the @ | Many photographers have a domain of their own, which names them and looks commercial. Throwaway addresses are better refused at sign-up: see the site setting `blocked_email_domains`. |
| Location and internet provider | Where someone lives doesn't make a post spam, and travelers and VPNs look suspicious. |
| Profile text | Here it is normal to link to one's own prints and workshops. This is the real loss: a harmless comment by someone who only has a spam link in their profile. |
| Photographs | The check reads text. An advertisement that is only a picture gets past it. |
| Reading and typing times | Discourse itself tells the AI not to judge by them alone, and the forms here record no typing time. |
| Trust level and number of posts | The check is only for the first posts at the lowest levels, so they are always nearly the same. |
| The names of whoever started the topic or wrote the post that is answered | They have nothing to do with it. A name can still be in a quote or a mention. |

Discourse's instructions for the AI go along too. They name the forum, its
description and its biggest categories, and hold whatever staff typed in the AI
plugin's **Spam** tab. Leave **Select agent** there on Discourse's own spam detector: one of
your own could have tools that look up a member's profile, for example.

The test button in that tab sends any post that staff enter, also an old member's or
a private message. Don't use it on those: members are told that they aren't sent.

If Discourse stops using this text or adds to it after an update
(`SpamCheckExtension`), or it can't be written, no request is sent. Members can post as always, but their
posts aren't checked. The admin dashboard then says that AI spam detection could not
scan posts because its model failed to respond. In this case the model is fine, and
`/logs` has the real reason. Discourse tries again for about three weeks, as long as
the author still counts as new.

## Members-only topics

With [`discourse-category-lockdown`](https://github.com/paviliondev/discourse-category-lockdown)
installed, a reader who opens a topic in a members-only category is sent to the
"redirect url" of that category. When that address has `from=forum` in it, this
plugin adds the topic's number:

```
https://www.example.com/member-hub/?from=forum            in the category's settings
https://www.example.com/member-hub/?from=forum&topic=123  where the reader is sent
```

The page can then ask `/latest.json?topic_ids=123` as a guest, and show the title
and photograph that the public topic lists show. A topic that guests can't find in
those lists gets no number.

A reader who is signed in on the forum gets `&signed-in=forum` too, with or
without a number. They have an account, so the page can offer them something else
than it offers a guest. A page that doesn't know the mark can ignore it.

The forum also remembers the topic for an hour. A Sign in button on that page,
`/session/sso?return_path=%2F`, then goes to that topic, once. An account that
can't read the topic goes to the forum's first page, or, if the button's address
ends in `&hub=1`, back to that page with `&signed-in=forum`. Add `hub=1` only on a
page that knows that mark, or the reader sees the guest's page after signing in.
The forum's own Log in button, pressed on a topic's page, comes back to that
topic. Discourse means to do that itself, but the browser doesn't send its note
of where the reader was. On other pages the button works as it does without this
plugin.

Other addresses, members and search engines are left alone. Without the lockdown
plugin this does nothing. See `lib/extensions/locked_topic_extension.rb`.

### Preview instead of the redirect

With `npn_submissions_topic_preview_enabled` on, a reader without a membership
stays on the forum and gets the first post of a photograph or project topic, with
a panel under it
that says how many critiques there are and how to join. The replies are left out
on the server. They aren't in the page, its print form, its feed, the embed, the
latest posts feed or search results. That reader can't reply either.

| Setting | What it does |
| --- | --- |
| `npn_submissions_topic_preview_enabled` | Turns previews on. Off by default, and off means everything above works as before. |
| `npn_submissions_topic_preview_search_engines` | On: search engines may index the preview pages. Off: the pages carry `noindex`. |
| `npn_submissions_topic_preview_more_url` | The "See how critique works" link in the panel. |

Search engines get the same preview as people. Turn previews on first and
`category_lockdown_allow_crawlers` off after it, so that Category Lockdown stops
marking the page as paywalled content. To go back, turn that setting on first and
previews off after it. While both are off, search engines are sent away from the
critiques.

Only the topics in the categories set in `npn_submissions_critique_category_id`
and `npn_submissions_project_category_id` have a preview. The topics in every
other locked category lead to the redirect, for search engines too. So does a
topic that guests can't find in the topic lists, or whose photograph is blurred.

Members can keep their own topics out of it at Preferences → Profile →
"Keep my topics for members only" (user custom field `npn_hide_from_visitors`).
The box is there before previews are turned on, so members can choose first.
Those topics keep the redirect, and readers without a membership no longer find
them in topic lists, the latest posts feed or search. They also leave
`/categories`, the "similar topics" of the composer, the sitemaps, and the page
for an address that doesn't exist. Discourse keeps that page's list for ten
minutes. The title still shows where someone linked to the topic, and on the
profiles of its author and of those who wrote in it.

See `lib/discourse_npn_submissions/topic_preview.rb`.

## Photographs in summary emails

Discourse shows a 64 pixel thumbnail for each popular topic in its summary
emails. With `npn_submissions_large_digest_photographs` on (the default), the
photograph fills the column instead, up to 618 pixels wide and 600 high.

Only Discourse's template for one popular topic is replaced
(`app/views_for_digest/`). After a core change to
`app/views/user_notifications/digest/_popular_topic.html.erb`, compare the two.

This takes the place of `discourse-custom-email-digest`. While that plugin is
installed its copy of the whole email is used, and this one has no effect.
Remove its `git clone` line from the container and rebuild.

## Admin dashboard

**Admin → Plugins → NPN Submissions** (admin-only; moderators have no access).
Shows drafts, submitted items, and failed submissions with user, title, type,
project method, topic link, timestamps, upload summary, and error messages for
troubleshooting.

## Testing

Backend specs (run inside the Discourse repo with plugins loaded):

```
LOAD_PLUGINS=1 bin/rspec plugins/discourse-npn-submissions/spec
```

Covered: the Submitter service (all types, validation, daily limit, tags,
categories, upload roles, failure handling), the post builders, draft ownership,
and the request/admin controllers. See the QA checklist below for manual
browser testing.

## Rollback

The plugin only creates ordinary topics, so rollback is low-risk:

1. Revert the header theme-component links to the old Custom Wizard routes.
2. Turn off `npn_submissions_enabled`.
3. To restore normal composer in the critique/project categories, clear
   `npn_submissions_managed_category_ids`.
4. Confirm normal site behavior returns.
5. Leave created topics in place (they are normal topics).
6. Leave the plugin's tables in place unless a deliberate cleanup is planned;
   drafts created in the plugin remain stored but are inaccessible while disabled.

Re-enabling Custom Wizard (if still installed) plus the steps above fully
restores the previous flow.

## License

MIT.
