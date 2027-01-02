import { apiInitializer } from "discourse/lib/api";
import NpnRawFileButton from "../components/npn-raw-file-button";

// Where the button goes: under the finished photograph, or inside the hidden
// notes of a post that asks for first impressions first. The cooked post itself
// says nothing about a raw file.
function place(element, { finished, first_impressions }, mount) {
  if (first_impressions) {
    const notes = element.querySelector(".spoiler, .spoiled");
    (notes ?? element).append(mount);
    return !notes;
  }
  // The last one: a revised version at the top of the post comes before it.
  const photograph = [
    ...element.querySelectorAll(
      `img[data-base62-sha1="${CSS.escape(finished.base62_sha1)}"]`
    ),
  ].pop();
  let block = photograph;
  while (block && block.parentElement !== element) {
    block = block.parentElement;
  }
  if (block) {
    block.after(mount);
  } else {
    element.append(mount);
  }
  return false;
}

export default apiInitializer((api) => {
  api.decorateCookedElement(
    (element, helper) => {
      const post = helper?.getModel?.();
      const topic = post?.topic;
      const about = topic?.npn_raw_file ?? topic?.npn_raw_file_editor;
      if (!about || post.post_number !== 1 || !helper.renderGlimmer) {
        return;
      }

      const mount = document.createElement("div");
      mount.className = "npn-raw-file";
      const exposed = place(element, about, mount);
      helper.renderGlimmer(mount, NpnRawFileButton, { topic, exposed });
    },
    { id: "npn-raw-file", onlyStream: true }
  );
});
