// Resolve the real focus target for a form field matched by CSS selector.
//
// A plain <input>/<textarea> is focused directly. In an NpnField the writing
// surface (`.d-editor-input`) is what takes focus. DEditor puts the field id on
// it in both modes: on a <textarea> in Markdown, and on ProseMirror's editable
// <div> in the rich editor.
export function resolveFieldFocusTarget(el) {
  if (!el) {
    return null;
  }
  return el.closest(".d-editor")?.querySelector(".d-editor-input") || el;
}

// Convenience: query by selector and focus the resolved target without
// scrolling the viewport (callers manage scroll separately).
export function focusFieldBySelector(selector) {
  const target = resolveFieldFocusTarget(document.querySelector(selector));
  target?.focus({ preventScroll: true });
  return target;
}

// Two presses on a button within this time are one double click.
export const DOUBLE_CLICK_MS = 500;

const CONTROLS = "input, textarea, button, select, [tabindex]";

// How long after taking focus ProseMirror may still scroll to its caret.
const CARET_SCROLL_MS = 200;

// Focus a target and bring it into view, `block` as in scrollIntoView. Scroll
// the editor's frame rather than its box: on iOS core moves the box itself far
// off screen for a moment as it is focused.
function focusAndReveal(target, frame, block) {
  const scroll = (behavior) => frame.scrollIntoView({ behavior, block });

  if (!target?.isContentEditable) {
    target?.focus({ preventScroll: true });
    scroll("smooth");
    return;
  }

  // ProseMirror scrolls its caret into view when the browser reports the new
  // selection, just after the focus. That stops a smooth scroll partway, with
  // the box under the site header, so jump there before focusing. On iOS the
  // box is still off screen at that point and the page goes to the top, so
  // jump again once ProseMirror is done, before the page is painted.
  scroll("instant");
  target.focus({ preventScroll: true });
  document.addEventListener(
    "selectionchange",
    () => requestAnimationFrame(() => scroll("instant")),
    { signal: AbortSignal.timeout(CARET_SCROLL_MS) }
  );
}

// Put the cursor in a field and scroll it into view. The selector names either
// a box (a plain input, or an NpnField's editor in whichever mode it is) or a
// wrapper. In a wrapper the upload zone comes first, since that is where the
// missing file goes and the controls before it belong to files already added.
// Otherwise it is the first control, such as the first of a group of cards.
export function revealField(selector, block) {
  const el = document.querySelector(selector);
  if (!el) {
    return;
  }
  const box = resolveFieldFocusTarget(el);
  const target = box.matches(`.d-editor-input, ${CONTROLS}`)
    ? box
    : box.querySelector(".npn-upload-zone input") ||
      box.querySelector(CONTROLS);
  const frame = target?.closest(".d-editor, .npn-upload-zone") || el;
  focusAndReveal(target, frame, block);
}

// Click handler for a link to a field, as in a form's missing-items box. The
// click event comes as a second argument, which this leaves alone.
export function goToField(selector) {
  revealField(selector, "center");
}
