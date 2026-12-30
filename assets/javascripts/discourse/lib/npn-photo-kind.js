// The kinds of picture every browser can draw and Discourse can make smaller
// copies of. Any other kind on the forum's list of allowed files (HEIC, TIFF,
// Photoshop and camera raw files, AVIF) is there to be downloaded. As a
// photograph in a form it would post as an empty frame, or without a picture
// in the topic lists.
import { capabilities } from "discourse/services/capabilities";
import { i18n } from "discourse-i18n";

const SHOWN = ["jpg", "jpeg", "png", "gif", "webp"];

// For the `accept` of a photograph's file box. Asked for any image, an iPhone
// can hand over the HEIC file as it is. Asked for these, it makes a JPG of it.
// Elsewhere such a list only hides other files in the file window, and the
// member never learns why. There the message below says it.
export function photoAccept() {
  return capabilities.isIOS
    ? "image/jpeg,image/png,image/gif,image/webp"
    : "image/*";
}

// A browser or a phone can leave another name on a JPG, like "photo.jfif" or
// "IMG_1.HEIC". Discourse goes by the file itself and puts the name right.
async function isShownInside(file) {
  try {
    const bytes = new Uint8Array(await file.slice(0, 12).arrayBuffer());
    const start = String.fromCharCode(...bytes);
    return /^(?:\xff\xd8\xff|\x89PNG|GIF8|RIFF[^]{4}WEBP)/.test(start);
  } catch {
    return false;
  }
}

// Call before uploading a photograph. When NPN can't show this kind of file,
// tells the member what to do and returns true: the caller must not upload it.
export async function refuseUnshownKind(file, { dialog }) {
  const extension = file?.name?.match(/\.(\w+)$/)?.[1].toLowerCase();
  if (!extension || SHOWN.includes(extension) || (await isShownInside(file))) {
    return false;
  }
  dialog.alert(
    ["heic", "heif"].includes(extension)
      ? i18n("npn_submissions.form.images.heic_not_shown")
      : i18n("npn_submissions.form.images.kind_not_shown", {
          kind: extension.toUpperCase(),
        })
  );
  return true;
}
