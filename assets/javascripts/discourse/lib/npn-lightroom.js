import { ajax } from "discourse/lib/ajax";
import { isTesting } from "discourse/lib/environment";
import getURL from "discourse/lib/get-url";
import DiscourseURL from "discourse/lib/url";

// The form's side of "Send to NPN" in Lightroom. See LightroomHandoff on the
// server.

const ASK_AGAIN_MS = isTesting() ? 10 : 1500;
// The server forgets the code by then.
const GIVE_UP_MS = 10 * 60 * 1000;

// Resolves to { file, title, keywords }, or to nothing when `stopped()` turns
// true meanwhile. Rejects when it didn't work out.
export async function photographFromLightroom(code, stopped) {
  const url = `/npn-submissions/lightroom/${encodeURIComponent(code)}`;
  await ajax(url, { type: "POST", ignoreUnsent: false });

  const giveUpAt = Date.now() + GIVE_UP_MS;
  let answer;
  while (!answer?.arrived) {
    if (stopped()) {
      return;
    }
    if (Date.now() > giveUpAt) {
      throw new Error("Nothing came from Lightroom");
    }
    answer = await ajax(url, { ignoreUnsent: false });
    if (!answer.arrived) {
      await new Promise((resolve) => setTimeout(resolve, ASK_AGAIN_MS));
    }
  }

  // ajax() can't hand over a file.
  const response = await fetch(getURL(`${url}/photograph`));
  if (!response.ok) {
    throw new Error(`The photograph answered ${response.status}`);
  }
  const file = new File([await response.blob()], "lightroom.jpg", {
    type: "image/jpeg",
  });
  // It would be forgotten in a few minutes anyway.
  ajax(url, { type: "DELETE", ignoreUnsent: false }).catch(() => {});
  return { file, title: answer.title, keywords: answer.keywords };
}

// Takes the code out of the address, so that a reload doesn't wait for another
// photograph. The form stays as it is.
export function forgetCode() {
  const { pathname, search } = window.location;
  const params = new URLSearchParams(search);
  if (params.has("lightroom")) {
    params.delete("lightroom");
    DiscourseURL.replaceState(`${pathname}?${params}`);
  }
}

// The tags that the member's Lightroom keywords name, as "Black and White" does
// black-and-white.
export function tagsForKeywords(keywords, allowedTags) {
  const named = keywords.map((keyword) =>
    keyword.trim().toLowerCase().replace(/\s+/g, "-")
  );
  return allowedTags.filter((tag) => named.includes(tag.toLowerCase()));
}
