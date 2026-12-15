import { apiInitializer } from "discourse/lib/api";

// The form's Markdown text boxes grow with what is typed. Browsers with
// `field-sizing: content` do that in CSS (npn-submissions.scss); this does it
// for the rest (Firefox, older Safari), which would otherwise leave a fixed
// box with a scrollbar.
const SELECTOR = ".npn-field__editor textarea.d-editor-input";

function grow(textarea) {
  textarea.style.height = "auto";
  textarea.style.height = `${textarea.scrollHeight + 2}px`;
}

export default apiInitializer(() => {
  if (
    typeof window === "undefined" ||
    window.CSS?.supports?.("field-sizing", "content")
  ) {
    return;
  }

  document.addEventListener("input", (event) => {
    if (event.target?.matches?.(SELECTOR)) {
      grow(event.target);
    }
  });

  // Text that arrives without typing (a restored draft, a picked idea) grows
  // the box the next time it gets focus.
  document.addEventListener("focusin", (event) => {
    if (event.target?.matches?.(SELECTOR)) {
      grow(event.target);
    }
  });
});
