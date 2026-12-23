// Size check for the forms' own uploads.
//
// The forms POST straight to /uploads.json instead of going through the
// composer's uploader, so they miss core's "file is too big" check. A file
// over the web server's body limit (app.yml upload_size, which should match
// max_attachment_size_kb) is then turned away by nginx with a bare 413 page,
// and popupAjaxError can only show the status code. This checks the size
// before uploading, and turns a 413 that still gets through into the same
// plain message.

import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

const MB = 1000 * 1000;

// The largest file the forms will send, in bytes, or null when no limit is
// set. Counted in decimal kilobytes so it stays a little under both
// max_attachment_size_kb (kibibytes) and nginx's matching "100m" (mebibytes).
export function maxUploadBytes(siteSettings) {
  const kb = Number(siteSettings?.max_attachment_size_kb);
  return kb > 0 ? kb * 1000 : null;
}

function megabytes(bytes) {
  const mb = bytes / MB;
  return mb >= 10 ? String(Math.round(mb)) : mb.toFixed(1);
}

function isPdf(file) {
  return file?.type === "application/pdf" || /\.pdf$/i.test(file?.name ?? "");
}

function isImage(file) {
  return (file?.type ?? "").startsWith("image/");
}

// The message to show for a file that is too big, whether we caught it
// before uploading or the server turned it away.
export function tooLargeMessage(file, siteSettings) {
  const limit = maxUploadBytes(siteSettings);
  const options = {
    name: file?.name ?? "",
    size: megabytes(file?.size ?? 0),
    limit: limit ? megabytes(limit) : "?",
  };
  if (isPdf(file)) {
    return i18n("npn_submissions.form.upload_size.too_large_pdf", options);
  }
  if (isImage(file)) {
    return i18n("npn_submissions.form.upload_size.too_large_image", options);
  }
  return i18n("npn_submissions.form.upload_size.too_large", options);
}

// True (after telling the member why) when the file is over the limit and
// should not be sent.
export function refuseOversizedUpload(file, { dialog, siteSettings }) {
  const limit = maxUploadBytes(siteSettings);
  if (!file || !limit || file.size <= limit) {
    return false;
  }
  dialog.alert(tooLargeMessage(file, siteSettings));
  return true;
}

export function isTooLargeError(error) {
  return error?.jqXHR?.status === 413;
}

// The connection dropped before the server answered. Core's ajax() stays silent
// about this unless the request has `ignoreUnsent: false`, and the form would
// wait for an answer for good, so every upload here passes it.
export function isConnectionError(error) {
  return error?.jqXHR?.readyState === 0;
}

// Use in place of popupAjaxError after a failed upload: a 413 gets the plain
// "too big" message, a dropped connection says what to do next, and anything
// else gets the usual error popup.
export function popupUploadError(error, file, { dialog, siteSettings }) {
  if (isTooLargeError(error)) {
    dialog.alert(tooLargeMessage(file, siteSettings));
  } else if (isConnectionError(error)) {
    dialog.alert(i18n("npn_submissions.form.upload_connection_lost"));
  } else {
    popupAjaxError(error);
  }
}

// The size over which the forms suggest a smaller export, in MB. Shared with
// the image-spec copy, so both follow the downsample threshold.
export function largePhotoMb(siteSettings) {
  return (
    parseInt(siteSettings.npn_submissions_downsample_threshold_mb, 10) || 3
  );
}

// Only for a real, known size. A missing one (restored drafts) is "unknown",
// so stay quiet rather than guess.
export function isLargePhoto(size, siteSettings) {
  return (
    typeof size === "number" && size > largePhotoMb(siteSettings) * 1024 * 1024
  );
}

// Discourse shrinks a photograph over its size limit while it handles the
// upload, and its answer gives the size after that. Keep the size of the
// member's own file beside it, for the "over 3 MB" warning. There is no upload
// when the member turns out to be signed out.
export function withSentSize(upload, file) {
  return upload && { ...upload, sent_filesize: file.size };
}
