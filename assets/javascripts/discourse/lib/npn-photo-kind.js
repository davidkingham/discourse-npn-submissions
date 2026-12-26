// The kinds of picture every browser can draw and Discourse can make smaller
// copies of. Any other kind on the forum's list of allowed files (HEIC, TIFF,
// Photoshop and camera raw files, AVIF) is there to be downloaded. As a
// photograph in a form it would post as an empty frame, or without a picture
// in the topic lists.
import { i18n } from "discourse-i18n";

const SHOWN = ["jpg", "jpeg", "png", "gif", "webp"];

// Call before uploading a photograph. When NPN can't show this kind of file,
// tells the member what to do and returns true: the caller must not upload it.
export function refuseUnshownKind(file, { dialog }) {
  const extension = file?.name?.match(/\.(\w+)$/)?.[1];
  if (!extension || SHOWN.includes(extension.toLowerCase())) {
    return false;
  }
  dialog.alert(
    i18n("npn_submissions.form.images.kind_not_shown", {
      kind: extension.toUpperCase(),
    })
  );
  return true;
}
