import { ajax } from "discourse/lib/ajax";
import { withSentSize } from "./npn-upload-size";

// A connection can go silent without breaking off. The browser then waits for
// good, and so did the member. So a file that gets nowhere for a while is given
// up. How long it has taken so far doesn't count: a photograph can need many
// minutes on a very slow line.
//
// The browser only sees the file move into the device's own buffer, in large
// pieces. On a line of 30 kbit/s they were up to 38 seconds apart.
const SENDING_MS = 120000;
// Once the last piece is in the buffer, nothing tells how far it is. On a slow
// line that can be most of a megabyte, so it gets the time for that.
const ANSWER_MS = 60000;
const BUFFER_BYTES = 1000000;
const SLOWEST_BYTES_PER_MS = 4;

function answerMs({ size }) {
  return ANSWER_MS + Math.min(size, BUFFER_BYTES) / SLOWEST_BYTES_PER_MS;
}

// Every upload of the forms goes through here. Resolves to the upload, or to
// nothing when the member turns out to be signed out. A connection that dropped
// or went silent rejects, see isConnectionError() and wentSilent().
export async function sendFile(file, fields = {}) {
  const body = new FormData();
  for (const [name, value] of Object.entries({
    upload_type: "composer",
    ...fields,
  })) {
    body.append(name, value);
  }
  body.append("file", file);

  let request, timer;
  const giveUpAfter = (ms) => {
    clearTimeout(timer);
    // A plain timer: test helpers wait for every run-loop timer.
    timer = setTimeout(() => request.abort(), ms);
  };
  giveUpAfter(SENDING_MS);
  try {
    request = ajax("/uploads.json", {
      type: "POST",
      data: body,
      processData: false,
      contentType: false,
      // See isConnectionError().
      ignoreUnsent: false,
      xhr() {
        const xhr = new XMLHttpRequest();
        xhr.upload.addEventListener("progress", () => giveUpAfter(SENDING_MS));
        xhr.upload.addEventListener("load", () => giveUpAfter(answerMs(file)));
        return xhr;
      },
    });
    return withSentSize(await request, file);
  } finally {
    clearTimeout(timer);
  }
}

export function wentSilent(error) {
  return error?.textStatus === "abort";
}
